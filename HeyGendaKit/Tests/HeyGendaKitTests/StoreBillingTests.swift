import Foundation
import Testing
@testable import HeyGendaKit

/// App Store billing rules (AL1-SPEC-0002, D-033, D-035, D-036): products, annual-first offers, who may buy, account
/// binding, duplicate deliveries, and finishing a transaction only after the server has answered for good.
struct StoreBillingTests {
    func entitlements(plan: String = "free", status: String = "none", state: String = "inactive", space: String = "personal",
                      rights: [String] = ["billing.manage", "workspace.manage"]) -> JSONObject {
        ["plan": .string(plan), "subscription_status": .string(status), "entitlement_state": .string(state),
         "space_type": .string(space), "entitlements": .array(rights.map(JSONValue.string))]
    }

    func report(_ id: String = "2000000000000001", product: String = "com.todelora.subscription.personal.year", token: UUID?) -> StoreTransactionReport {
        StoreTransactionReport(transactionId: id, originalTransactionId: "2000000000000001", productId: product,
                               appAccountToken: token, environment: "Sandbox", signedTransaction: "eyJhbGciOiJFUzI1NiJ9.e30.sig")
    }

    // MARK: products

    @Test func theFourD026ProductsRoundTripAndNothingElseParses() {
        #expect(StoreProduct.all.map(\.id) == [
            "com.todelora.subscription.personal.year", "com.todelora.subscription.personal.month",
            "com.todelora.subscription.family.year", "com.todelora.subscription.family.month",
        ])
        for p in StoreProduct.all { #expect(StoreProduct(id: p.id) == p) }
        for bad in ["com.todelora.subscription.enterprise.year", "com.todelora.subscription.personal.week",
                    "com.todelora.subscription.personal", "com.todelora.subscription.personal.year.x", "personal.year", ""] {
            #expect(StoreProduct(id: bad) == nil, "\(bad)")
        }
    }

    @Test func eachPlanHasOneSubscriptionGroupSoOneAppleIDCannotPayTwiceForIt() {
        #expect(Set(StoreProduct.all.map(\.group)) == ["todelora.personal", "todelora.family"])
        #expect(StoreProduct(plan: .personal, cadence: .year).group == StoreProduct(plan: .personal, cadence: .month).group)
    }

    // MARK: offers (D-033)

    @Test func offersAreAnnualFirstWithTheTotalAndFrequencyAndNoSaleWords() {
        let offers = StoreOffer.ordered([
            StoreOffer(product: .init(plan: .family, cadence: .month), displayPrice: "€10.00"),
            StoreOffer(product: .init(plan: .personal, cadence: .month), displayPrice: "€5.00"),
            StoreOffer(product: .init(plan: .family, cadence: .year), displayPrice: "€60.00"),
            StoreOffer(product: .init(plan: .personal, cadence: .year), displayPrice: "€30.00"),
        ])
        #expect(offers.map(\.id) == StoreProduct.all.map(\.id))
        #expect(offers[0].priceLine == "€30.00 a year, billed yearly")
        #expect(offers[1].priceLine == "€5.00 a month, billed monthly")
        for o in offers {
            let line = o.priceLine.lowercased()
            for word in ["save", "%", "off", "discount", "deal", "free", "only"] { #expect(!line.contains(word), "\(line)") }
        }
    }

    // MARK: who may buy

    @Test func purchasesAreOfferedOnlyWhenEnabledSignedInAndKnown() {
        #expect(StorePurchaseEligibility.decide(storeEnabled: false, signedIn: true, entitlements: entitlements()) == .notOffered)
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: false, entitlements: nil) == .signInFirst)
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: nil) == .notOffered)
    }

    @Test func theOwnerOfAFreeSpaceIsOfferedThePlanThatFitsIt() {
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: entitlements()) == .available(.personal))
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: entitlements(space: "family")) == .available(.family))
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: entitlements(space: "organization")) == .noStorePlan)
    }

    @Test func aMemberCannotBuyForTheSpace() {
        let member = entitlements(space: "family", rights: ["sync.read", "sync.write"])
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: member) == .ownerOnly)
    }

    @Test func aSpaceWithAPaidPlanIsNeverSoldASecondOne() {
        for (status, state) in [("active", "active"), ("grace", "grace"), ("none", "active")] {
            let paid = entitlements(plan: "personal", status: status, state: state)
            #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: paid) == .alreadySubscribed(plan: "personal"))
        }
        // A manual or Enterprise grant counts too.
        let enterprise = entitlements(plan: "enterprise", status: "active", state: "active", space: "organization")
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: enterprise) == .alreadySubscribed(plan: "enterprise"))
        // An ended plan (read-only or after) may be bought again.
        let ended = entitlements(plan: "personal", status: "read_only", state: "read_only")
        #expect(StorePurchaseEligibility.decide(storeEnabled: true, signedIn: true, entitlements: ended) == .available(.personal))
    }

    @Test func everyRefusalIsExplainedInPlainWords() {
        let cases: [StorePurchaseEligibility] = [.signInFirst, .ownerOnly, .noStorePlan, .alreadySubscribed(plan: "family")]
        for c in cases { #expect(!(c.explanation ?? "").isEmpty) }
        #expect(StorePurchaseEligibility.available(.personal).explanation == nil)
    }

    // MARK: account binding

    @Test func theAccountTokenIsAStableVersion5UUIDPerAccount() {
        let a = StoreAccountToken.make(accountId: "0b6f5a8e-9a65-4a3e-8f0a-6f8f3b3c1d21")
        #expect(a == StoreAccountToken.make(accountId: "0b6f5a8e-9a65-4a3e-8f0a-6f8f3b3c1d21"))
        #expect(a != StoreAccountToken.make(accountId: "0b6f5a8e-9a65-4a3e-8f0a-6f8f3b3c1d22"))
        let s = a.uuidString
        #expect(Array(s)[14] == "5")
        #expect("89AB".contains(Array(s)[19]))
        #expect(!s.lowercased().contains("0b6f5a8e")) // the account id is not readable from the token
    }

    // MARK: transactions

    @Test func aTransactionForThisAccountIsSubmittedAndFinishedOnlyAfterAFinalAnswer() {
        let me = "user-1"
        var ledger = StoreTransactionLedger()
        let r = report(token: StoreAccountToken.make(accountId: me))
        #expect(ledger.action(for: r, accountId: me) == .submit)
        #expect(ledger.record(.notReady, for: r) == false)
        #expect(ledger.record(.pending, for: r) == false)
        #expect(ledger.action(for: r, accountId: me) == .submit) // delivered again later: tried again
        #expect(ledger.record(.applied, for: r) == true)
        #expect(ledger.action(for: r, accountId: me) == .ignoreDuplicate)
    }

    @Test func aRejectedTransactionIsFinishedAndNotTriedAgain() {
        var ledger = StoreTransactionLedger()
        let r = report(token: StoreAccountToken.make(accountId: "u"))
        #expect(ledger.record(.rejected(reason: "APP_STORE_TRANSACTION_INVALID"), for: r) == true)
        #expect(ledger.action(for: r, accountId: "u") == .ignoreDuplicate)
    }

    @Test func aRefundOfASettledPurchaseIsStillSubmittedOnce() {
        let me = "user-1"
        var ledger = StoreTransactionLedger()
        let bought = report(token: StoreAccountToken.make(accountId: me))
        #expect(ledger.record(.applied, for: bought) == true)
        let refunded = StoreTransactionReport(transactionId: bought.transactionId, originalTransactionId: bought.originalTransactionId,
                                              productId: bought.productId, appAccountToken: bought.appAccountToken,
                                              environment: "Sandbox", signedTransaction: bought.signedTransaction, revoked: true)
        #expect(ledger.action(for: refunded, accountId: me) == .submit) // same transaction, now revoked: news for the server
        #expect(ledger.record(.applied, for: refunded) == true)
        #expect(ledger.action(for: refunded, accountId: me) == .ignoreDuplicate)
        #expect(ledger.action(for: bought, accountId: me) == .ignoreDuplicate)
    }

    @Test func anotherAccountsPurchaseIsNeverAppliedHere() {
        let ledger = StoreTransactionLedger()
        let theirs = report(token: StoreAccountToken.make(accountId: "someone-else"))
        #expect(ledger.action(for: theirs, accountId: "me") == .belongsToAnotherAccount)
    }

    @Test func signedOutOrUnknownProductsAreNotSubmitted() {
        let ledger = StoreTransactionLedger()
        #expect(ledger.action(for: report(token: nil), accountId: nil) == .waitForSignIn)
        #expect(ledger.action(for: report(product: "com.other.app.pro", token: nil), accountId: "me") == .unknownProduct)
        // Bought before a token existed (or outside the app): the server decides the binding.
        #expect(ledger.action(for: report(token: nil), accountId: "me") == .submit)
    }

    @Test func theProductionVerifierOffersNothingUntilTheServerCanVerify() async {
        let v = ServerStoreVerifier()
        #expect(await v.isReady() == false)
        #expect(await v.submit(report(token: nil), tenant: "t") == .notReady)
    }

    @Test func messagesNeverClaimAPlanTheServerHasNotGiven() {
        #expect(StorePurchaseMessage.text(for: .notReady).contains("saved"))
        #expect(!StorePurchaseMessage.text(for: .notReady).lowercased().contains("active"))
        #expect(!StorePurchaseMessage.text(for: .pending).lowercased().contains("is active"))
        #expect(StorePurchaseMessage.text(for: .rejected(reason: "x")).contains("not been given a plan"))
    }
}
