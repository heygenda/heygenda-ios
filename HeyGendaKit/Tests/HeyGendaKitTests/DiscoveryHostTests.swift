import Foundation
import Testing
@testable import HeyGendaKit

/// API hosts a signed discovery manifest may list (AL1-SPEC-0028 R04): todelora.dev joins heygenda.dev and alondra1.dev
/// as Dev zones, todelora.com joins heygenda.com for prod; never across environments, never another domain.
struct DiscoveryHostTests {
    @Test func devAcceptsTheTodeloraZoneNextToTheEarlierOnes() {
        for host in ["api.todelora.dev", "eu1-api.todelora.dev", "api.heygenda.dev", "eu1-api.heygenda.dev", "api.alondra1.dev"] {
            #expect(Discovery.endpointURL("https://\(host)", environment: "dev")?.host == host, "\(host)")
        }
    }

    @Test func prodAcceptsOnlyProdZones() {
        #expect(Discovery.endpointURL("https://api.todelora.com", environment: "prod") != nil)
        #expect(Discovery.endpointURL("https://api.heygenda.com", environment: "prod") != nil)
        #expect(Discovery.endpointURL("https://api.todelora.dev", environment: "prod") == nil)
        #expect(Discovery.endpointURL("https://api.todelora.com", environment: "dev") == nil)
    }

    @Test func lookalikesAndOtherShapesAreRefused() {
        for text in ["https://api.todelora.dev.evil.example", "https://evil-todelora.dev", "https://api.todelora.devx",
                     "http://api.todelora.dev", "https://www.todelora.dev", "https://API.todelora.dev",
                     "https://api.todelora.dev/v1", "https://x.api.todelora.dev"] {
            #expect(Discovery.endpointURL(text, environment: "dev") == nil, "\(text)")
        }
    }
}
