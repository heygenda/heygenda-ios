import CryptoKit
import Foundation

// Store billing, Apple App Store (AL1-SPEC-0002, D-035, D-036). This file holds the rules and has no StoreKit in it, so
// every rule is tested on any Mac; HeyGendaUI's AppStoreBilling talks to StoreKit and asks these rules what to do.
//
// - Prices and cadences are D-026's: Personal €5 a month or €30 a year, Family & Friends €10 a month or €60 a year.
//   The App Store shows its own localized price; the app never computes or advertises a saving (D-033).
// - A purchase never unlocks anything by itself. The signed transaction goes to the server, which verifies it with the
//   App Store Server API and grants the plan to the space; the app then shows the server's entitlements. Until the
//   server can verify, the transaction is left unfinished so StoreKit delivers it again later (nothing is lost).
// - Sandbox and DEV only (D-036): purchases are offered only when the build says so (HEYGENDA_STORE_BILLING=sandbox)
//   and the server can verify them. No production activation, no submission, no live payments.

/// A paid plan sold in the stores. Enterprise is never sold in an app (AL1-SPEC-0002 scope).
public enum StorePlan: String, CaseIterable, Sendable {
    case personal, family

    /// The space type the plan fits (heygenda-backend `internal/billing`, ErrPlanSpaceType).
    public var spaceType: String { rawValue }
}

public enum StoreCadence: String, CaseIterable, Sendable {
    case year, month
}

/// The four store products. The identifiers are this client's proposal for App Store Connect (one auto-renewable
/// subscription group per plan); the owner creates them there. They never carry a price: the store and the server's
/// catalog do.
public struct StoreProduct: Hashable, Sendable {
    public let plan: StorePlan
    public let cadence: StoreCadence

    public init(plan: StorePlan, cadence: StoreCadence) { self.plan = plan; self.cadence = cadence }

    public static let prefix = "com.todelora.subscription."

    /// "com.todelora.subscription.personal.year".
    public var id: String { StoreProduct.prefix + plan.rawValue + "." + cadence.rawValue }

    public init?(id: String) {
        guard id.hasPrefix(StoreProduct.prefix) else { return nil }
        let parts = id.dropFirst(StoreProduct.prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let plan = StorePlan(rawValue: String(parts[0])), let cadence = StoreCadence(rawValue: String(parts[1]))
        else { return nil }
        self.init(plan: plan, cadence: cadence)
    }

    public static let all: [StoreProduct] = StorePlan.allCases.flatMap { plan in StoreCadence.allCases.map { StoreProduct(plan: plan, cadence: $0) } }

    /// The subscription group: switching cadence inside a plan is an upgrade or downgrade the store handles; a second
    /// group would let one Apple ID pay twice, so each plan has exactly one.
    public var group: String { "todelora." + plan.rawValue }
}

/// One way to subscribe, as the plans screen shows it.
public struct StoreOffer: Equatable, Sendable, Identifiable {
    public let product: StoreProduct
    /// The store's localized total for one period ("€30.00"), never computed by the app.
    public let displayPrice: String
    public var id: String { product.id }

    public init(product: StoreProduct, displayPrice: String) { self.product = product; self.displayPrice = displayPrice }

    /// "€30.00 a year, billed yearly" / "€5.00 a month, billed monthly": the actual total and how often it is charged
    /// (D-033), no saving, badge or sale words.
    public var priceLine: String {
        product.cadence == .year ? "\(displayPrice) a year, billed yearly" : "\(displayPrice) a month, billed monthly"
    }

    /// Annual first, monthly as the plain alternative (D-033); plans in catalog order.
    public static func ordered(_ offers: [StoreOffer]) -> [StoreOffer] {
        func rank(_ o: StoreOffer) -> (Int, Int) {
            (StorePlan.allCases.firstIndex(of: o.product.plan) ?? 9, o.product.cadence == .year ? 0 : 1)
        }
        return offers.sorted { rank($0) < rank($1) }
    }
}

/// Whether this account may buy a plan for the space it is in, decided from the server's entitlements
/// (`GET /v1/me/entitlements`), never from anything cached on the device.
public enum StorePurchaseEligibility: Equatable, Sendable {
    /// Purchases are not offered in this build or the server cannot verify them yet.
    case notOffered
    case signInFirst
    /// Only the space owner (billing.manage) pays for a space.
    case ownerOnly
    /// Organization spaces (and anything else) have no store plan.
    case noStorePlan
    /// The space already has a paid plan: never sell a second one (D-035 "prevent duplicate purchases").
    case alreadySubscribed(plan: String)
    case available(StorePlan)

    public static func decide(storeEnabled: Bool, signedIn: Bool, entitlements: JSONObject?) -> StorePurchaseEligibility {
        guard storeEnabled else { return .notOffered }
        guard signedIn else { return .signInFirst }
        guard let e = entitlements else { return .notOffered } // unknown state: offer nothing
        let plan = e.string("plan") ?? "free"
        // Any plan other than Free that is active or in grace blocks a second purchase; read-only and ended do not.
        if plan != "free", ["active", "grace"].contains(e.string("subscription_status") ?? "") || ["active", "grace"].contains(e.string("entitlement_state") ?? "") {
            return .alreadySubscribed(plan: plan)
        }
        guard let fits = StorePlan.allCases.first(where: { $0.spaceType == e.string("space_type") }) else { return .noStorePlan }
        let rights = (e.array("entitlements") ?? []).compactMap(\.string)
        guard rights.contains("billing.manage") else { return .ownerOnly }
        return .available(fits)
    }

    /// What the plans screen says instead of the buttons; nil when the buttons are shown.
    public var explanation: String? {
        switch self {
        case .notOffered: return nil
        case .signInFirst: return "Sign in to subscribe. Your plan belongs to your account and works on every device."
        case .ownerOnly: return "Only the owner of this space can change its plan."
        case .noStorePlan: return "This space's plan is arranged with Todelora, not in the App Store."
        case .alreadySubscribed: return "This space already has a plan. Manage it where you subscribed."
        case .available: return nil
        }
    }
}

/// The App Store's `appAccountToken`: a UUID that binds a purchase to a Todelora account. It is derived from the
/// account id (UUID version 5, RFC 9562), so a restore on another device yields the same token and the server can refuse a
/// transaction whose token belongs to someone else. It reveals nothing about the account without the account id.
public enum StoreAccountToken {
    /// Fixed namespace for Todelora account tokens (random, never changes).
    static let namespace: [UInt8] = [0x6b, 0x0f, 0x3e, 0x52, 0x8a, 0x41, 0x4c, 0x2d, 0x9e, 0x57, 0x13, 0xc4, 0xa0, 0x8d, 0x2b, 0x71]

    public static func make(accountId: String) -> UUID {
        var digest = Array(Insecure.SHA1.hash(data: Data(namespace + Array(accountId.utf8))))
        digest[6] = (digest[6] & 0x0f) | 0x50 // version 5
        digest[8] = (digest[8] & 0x3f) | 0x80 // RFC variant
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                           digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
    }
}

/// A verified-by-StoreKit transaction as the app hands it to the server. `signedTransaction` is the App Store's JWS;
/// the server verifies it again with the App Store Server API and never trusts the other fields on their own.
public struct StoreTransactionReport: Equatable, Sendable {
    public let transactionId: String
    public let originalTransactionId: String
    public let productId: String
    public let appAccountToken: UUID?
    /// "Sandbox", "Xcode" or "Production" (StoreKit's AppStore.Environment).
    public let environment: String
    public let signedTransaction: String
    public let revoked: Bool

    public init(transactionId: String, originalTransactionId: String, productId: String, appAccountToken: UUID?,
                environment: String, signedTransaction: String, revoked: Bool = false) {
        self.transactionId = transactionId; self.originalTransactionId = originalTransactionId; self.productId = productId
        self.appAccountToken = appAccountToken; self.environment = environment; self.signedTransaction = signedTransaction
        self.revoked = revoked
    }
}

/// The server's answer to a reported transaction.
public enum StoreVerification: Equatable, Sendable {
    /// Verified and applied to the space; the app reloads entitlements and finishes the transaction.
    case applied
    /// The store has not completed it (Ask to Buy, pending payment): keep it, StoreKit reports the outcome.
    case pending
    /// Never valid (wrong app, forged, another account's): finish it so it is not offered again; the store refunds
    /// nothing because the server granted nothing.
    case rejected(reason: String)
    /// The server cannot verify App Store transactions yet (today: `503 BILLING_NOT_READY`) or is unreachable: keep it
    /// unfinished, StoreKit delivers it again at the next launch.
    case notReady
}

/// The server side of App Store purchases.
public protocol StoreVerifier: Sendable {
    /// Whether the server verifies App Store transactions at all; purchases are not offered while it does not.
    func isReady() async -> Bool
    func submit(_ report: StoreTransactionReport, tenant: String) async -> StoreVerification
}

/// The production verifier. heygenda-backend has no App Store verification endpoint yet (its checkout and portal answer
/// `503 BILLING_NOT_READY`; AL1-SPEC-0002 execution record), so it reports "not ready" without calling anything. When the
/// backend publishes the endpoint in contract/openapi.yaml, this calls it; until then no purchase is offered.
public struct ServerStoreVerifier: StoreVerifier {
    public init() {}
    public func isReady() async -> Bool { false }
    public func submit(_ report: StoreTransactionReport, tenant: String) async -> StoreVerification { .notReady }
}

/// What to do with one transaction StoreKit delivered (at purchase, from `Transaction.updates`, or on restore).
public enum StoreTransactionAction: Equatable, Sendable {
    /// Send it to the server for the active space.
    case submit
    /// Already settled in this run (StoreKit delivers the same one more than once): do nothing.
    case ignoreDuplicate
    /// Bound to another Todelora account (a shared Apple ID, or someone else signed in here): never apply it to this
    /// account, leave it for the account that bought it.
    case belongsToAnotherAccount
    /// Not one of ours.
    case unknownProduct
    /// Nobody is signed in: keep it until someone is.
    case waitForSignIn
}

/// Keeps track of transactions within a run: deduplicates, decides which to submit, and when StoreKit may finish them.
/// Finishing tells the App Store the purchase was delivered, so it happens only after the server has answered for good.
public struct StoreTransactionLedger: Sendable {
    public private(set) var settled: Set<String> = []

    public init() {}

    /// A refund or revocation arrives as the same transaction again, now revoked: it is news for the server, not a
    /// duplicate of the purchase that was already settled.
    public static func key(_ report: StoreTransactionReport) -> String { report.revoked ? report.transactionId + ".revoked" : report.transactionId }

    public func action(for report: StoreTransactionReport, accountId: String?) -> StoreTransactionAction {
        if settled.contains(StoreTransactionLedger.key(report)) { return .ignoreDuplicate }
        guard StoreProduct(id: report.productId) != nil else { return .unknownProduct }
        guard let accountId else { return .waitForSignIn }
        if let token = report.appAccountToken, token != StoreAccountToken.make(accountId: accountId) { return .belongsToAnotherAccount }
        return .submit
    }

    /// Records the server's answer; returns whether StoreKit should finish the transaction now.
    public mutating func record(_ verification: StoreVerification, for report: StoreTransactionReport) -> Bool {
        switch verification {
        case .applied, .rejected:
            settled.insert(StoreTransactionLedger.key(report))
            return true
        case .pending, .notReady:
            return false
        }
    }
}

/// What the plans screen says after a purchase attempt.
public enum StorePurchaseMessage {
    public static func text(for verification: StoreVerification) -> String {
        switch verification {
        case .applied: return "Your plan is active on this account."
        case .pending: return "The App Store is waiting for approval. Your plan starts when it is approved."
        case .rejected: return "This purchase can't be used for this account. You have not been given a plan; contact support if you were charged."
        case .notReady: return "Your purchase is saved with the App Store. Todelora will apply it when it can reach the server."
        }
    }

    public static let cancelled = "No purchase was made."
    public static let restoredNothing = "No App Store subscription was found for this Apple ID."
}
