import Foundation
import Testing
@testable import HeyGendaKit

/// Discovery keys, sources and join-link hosts by environment (D-041): a binary trusts only the environment it was built
/// for; prod accepts only todelora.com/heygenda.com API hosts and the app.todelora.com join page.
struct EnvironmentSelectionTests {
    static let prodKey = "qkswcVQ7qIKddpFhr/IMJ4kDwev5ZxByITr0Gh7UbSE=" // todelora/infra discovery/trust/prod.json

    #if TODELORA_PROD
    @Test func prodBuildCarriesTheProdSignerAndSources() {
        #expect(Discovery.compiledEnvironment == "prod")
        #expect(Discovery.trust(for: "prod").map(\.keyId) == ["prod-2026-1"])
        #expect(Discovery.trust(for: "prod").map(\.environment) == ["prod"])
        #expect(Discovery.trust(for: "prod").first?.publicKey == Data(base64Encoded: Self.prodKey))
        #expect(Discovery.sources(for: "prod").map(\.absoluteString) == ["https://config.todelora.com/manifest.json", "https://config2.todelora.com/manifest.json"])
        // No Dev keys or sources in a prod binary: a missing bundle key (dev) means no cloud, never Dev.
        #expect(Discovery.trust(for: "dev").isEmpty && Discovery.sources(for: "dev").isEmpty)
        #expect(EndpointResolver(cacheURL: nil).environment == "prod")
    }
    #else
    @Test func devBuildCarriesTheDevSignerAndSourcesOnly() {
        #expect(Discovery.compiledEnvironment == "dev")
        #expect(Discovery.trust(for: "dev").map(\.keyId) == ["dev-2026-1"])
        #expect(Discovery.sources(for: "dev").map(\.absoluteString) == ["https://config.todelora.dev/manifest.json", "https://config2.todelora.dev/manifest.json"])
        // A DEV binary carries no production key or source: a bundle saying prod resolves nothing.
        #expect(Discovery.trust(for: "prod").isEmpty && Discovery.sources(for: "prod").isEmpty)
        let resolver = EndpointResolver(cacheURL: nil)
        #expect(resolver.environment == "dev" && resolver.sources == Discovery.devSources && resolver.trust.map(\.keyId) == ["dev-2026-1"])
    }

    @Test func aDevBinaryAskedForProdResolvesNothing() async {
        #expect(await EndpointResolver(environment: "prod", cacheURL: nil).resolve().isEmpty)
    }
    #endif

    @Test func unknownEnvironmentsHaveNothing() {
        for env in ["", "staging", "PROD"] {
            #expect(Discovery.trust(for: env).isEmpty && Discovery.sources(for: env).isEmpty && SharedListRules.webHosts(for: env).isEmpty)
        }
    }

    @Test func prodRefusesDevHosts() {
        for host in ["api.todelora.dev", "eu1-api.todelora.dev", "api.heygenda.dev", "api.alondra1.dev", "127.0.0.1", "localhost"] {
            #expect(Discovery.endpointURL("https://\(host)", environment: "prod") == nil, "\(host)")
        }
        #expect(Discovery.endpointURL("https://eu1-api.todelora.com", environment: "prod")?.host == "eu1-api.todelora.com")
    }

    @Test func prodTrustRefusesDevSignedManifests() {
        // A manifest signed with a key of another environment is refused before anything in it is read.
        let prod = [Discovery.TrustedKey(keyId: "prod-2026-1", environment: "prod", publicKeyBase64: Self.prodKey)]
        let sig = #"{"alg":"Ed25519","key_id":"dev-2026-1","signature":"\#(String(repeating: "A", count: 86))=="}"#
        let result = Discovery.verify(manifest: Data("{}".utf8), signature: Data(sig.utf8), environment: "prod", trust: prod, now: Date(), cached: nil)
        #expect(result.failure == .untrustedKey)
    }

    @Test func joinLinksFollowTheEnvironment() {
        let token = "a1l_" + String(repeating: "x", count: 20) // synthetic, never a real invitation
        let prodLink = URL(string: "https://app.todelora.com/shared/join#\(token)")!
        #expect(SharedListRules.inviteToken(from: prodLink, environment: "prod") == token)
        #expect(SharedListRules.inviteToken(from: prodLink, environment: "dev") == nil)
        for dev in ["app.todelora.dev", "app.heygenda.dev", "app.alondra1.dev"] {
            let link = URL(string: "https://\(dev)/shared/join#\(token)")!
            #expect(SharedListRules.inviteToken(from: link, environment: "prod") == nil, "\(dev)")
            #expect(SharedListRules.inviteToken(from: link, environment: "dev") == token, "\(dev)")
        }
        #expect(SharedListRules.inviteToken(from: URL(string: "todelora://shared/join#\(token)")!, environment: "prod") == token)
        #expect(SharedListRules.token(fromPasted: prodLink.absoluteString, environment: "prod") == token)
        // Pasting keeps taking the code after # from any text (it is only the code, checked by the environment's own
        // API); what the environment decides is which Web links the app opens by itself.
    }
}

private extension Result {
    var failure: Failure? { if case .failure(let f) = self { f } else { nil } }
}
