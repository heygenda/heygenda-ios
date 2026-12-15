import Foundation
import Testing
import HeyGendaKit
@testable import HeyGendaUI

/// Environment of the Apple apps (D-041, AL1-SPEC-0022 "Native"): the bundle's HeyGendaEnvironment key names it, the
/// binary carries the discovery keys and sources of one environment only, prod never takes a fixed address.
struct BuildEnvironmentTests {
    @Test func onlyTheExactProdValueMeansProd() {
        #expect(BuildEnvironment.environmentName(bundleValue: "prod") == "prod")
        #expect(BuildEnvironment.environmentName(bundleValue: "dev") == "dev")
        for other: Any? in [nil, "", "PROD", "Prod", " prod", "production", "staging", 1, true] {
            #expect(BuildEnvironment.environmentName(bundleValue: other) == "dev", "\(String(describing: other))")
        }
    }

    @Test func aBundleWithoutTheKeyIsDev() {
        // The test runner has no HeyGendaEnvironment key: the same result as every DEV build so far.
        #expect(BuildEnvironment.current(platform: "macos").name == "dev")
    }

    @Test func prodNeverTakesAFixedAddress() {
        let local = URL(string: "http://127.0.0.1:8080")!
        #expect(BuildEnvironment(name: "prod", fixedAPI: local, feedbackURL: nil, platform: "macos").fixedAPI == nil)
        #expect(BuildEnvironment.fixedAPI("http://127.0.0.1:8080", environment: "prod") == nil)
        #expect(BuildEnvironment.fixedAPI("https://api.todelora.dev", environment: "prod") == nil)
        #expect(BuildEnvironment.fixedAPI("https://api.todelora.com", environment: "prod") == nil)
        #expect(!BuildEnvironment.allowsFixedAPI("prod"))
        #expect(!BuildEnvironment.allowsFixedAPI("other"))
    }

    @Test func prodLinksTheProductionWebsite() {
        let env = BuildEnvironment(name: "prod", fixedAPI: nil, feedbackURL: nil, platform: "ios")
        #expect(env.website?.absoluteString == "https://todelora.com")
        #expect(env.privacyURL?.absoluteString == "https://todelora.com/privacy/")
        #expect(env.termsURL?.absoluteString == "https://todelora.com/terms/")
        #expect(env.legalNoticeURL?.absoluteString == "https://todelora.com/legal/")
    }

    @Test func storeSandboxStaysDevOnly() {
        #expect(!BuildEnvironment(name: "prod", fixedAPI: nil, feedbackURL: nil, platform: "ios", storeBilling: true).storeBilling)
        #expect(BuildEnvironment(name: "dev", fixedAPI: nil, feedbackURL: nil, platform: "ios", storeBilling: true).storeBilling)
    }

    #if !TODELORA_PROD
    @Test func devIsUnchanged() {
        // The DEV build: the dev environment, the Dev website, fixed devserver addresses as before, the Dev keys only.
        #expect(Discovery.compiledEnvironment == "dev")
        #expect(BuildEnvironment.allowsFixedAPI("dev"))
        for ok in ["http://127.0.0.1:8080", "http://localhost:8080", "https://api.todelora.dev", "https://eu1-api.heygenda.dev", "https://api.alondra1.dev"] {
            #expect(BuildEnvironment.fixedAPI(ok, environment: "dev")?.absoluteString == ok, "\(ok)")
        }
        for bad in ["https://api.todelora.com", "https://evil.example", "https://api.todelora.dev.evil.example"] {
            #expect(BuildEnvironment.fixedAPI(bad, environment: "dev") == nil, "\(bad)")
        }
        #expect(BuildEnvironment(name: "dev", fixedAPI: nil, feedbackURL: nil, platform: "ios").website?.absoluteString == "https://todelora.dev")
    }
    #else
    @Test func aProdBinaryNeverTakesAFixedAddress() {
        // Even when its bundle key is missing (dev-safe fallback), a binary built for prod refuses the devserver.
        #expect(Discovery.compiledEnvironment == "prod")
        #expect(!BuildEnvironment.allowsFixedAPI("dev"))
        #expect(BuildEnvironment.fixedAPI("http://127.0.0.1:8080", environment: "dev") == nil)
    }
    #endif
}
