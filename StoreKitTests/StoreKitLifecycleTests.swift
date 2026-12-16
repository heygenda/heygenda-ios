import Foundation
import HeyGendaKit
import HeyGendaUI
import StoreKit
import StoreKitTest
import XCTest

/// App Store subscription lifecycle with StoreKit Testing (AL1-SPEC-0002 "test each store independently", Apple part;
/// D-036: local StoreKit configuration only, no App Store Connect, no real purchase). The real `AppStoreBilling` runs
/// against `Todelora.storekit` and a fake server verifier that records what it is sent and answers as each test says.
/// Nothing here can unlock a plan: the fake account's entitlements never change on the client.
@MainActor
final class StoreKitLifecycleTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Todelora", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.askToBuyEnabled = false
        session.clearTransactions()
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
    }

    // MARK: catalog (D-026, D-033)

    func testTheLocalCatalogHasTheFourD026SubscriptionsInEurosWithoutTrials() async throws {
        let products = try await Product.products(for: StoreProduct.all.map(\.id))
        XCTAssertEqual(Set(products.map(\.id)), Set(StoreProduct.all.map(\.id)))
        let price = Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0.price) })
        XCTAssertEqual(price["com.todelora.subscription.personal.month"], 5)
        XCTAssertEqual(price["com.todelora.subscription.personal.year"], 30)
        XCTAssertEqual(price["com.todelora.subscription.family.month"], 10)
        XCTAssertEqual(price["com.todelora.subscription.family.year"], 60)
        var groups: [StorePlan: Set<String>] = [:]
        for p in products {
            XCTAssertEqual(p.type, .autoRenewable, p.id)
            XCTAssertEqual(p.priceFormatStyle.currencyCode, "EUR", p.id)
            let sub = try XCTUnwrap(p.subscription, p.id)
            XCTAssertNil(sub.introductoryOffer, "no trial or introductory price (D-026): \(p.id)")
            XCTAssertTrue(sub.promotionalOffers.isEmpty, p.id)
            let product = try XCTUnwrap(StoreProduct(id: p.id))
            XCTAssertEqual(sub.subscriptionPeriod.unit, product.cadence == .year ? .year : .month, p.id)
            XCTAssertEqual(sub.subscriptionPeriod.value, 1, p.id)
            groups[product.plan, default: []].insert(sub.subscriptionGroupID)
        }
        XCTAssertEqual(groups[.personal]?.count, 1)
        XCTAssertEqual(groups[.family]?.count, 1)
        XCTAssertNotEqual(groups[.personal], groups[.family], "one subscription group per plan")

        let store = billing(FakeVerifier(.applied), FakeAccount())
        await store.billing.load()
        XCTAssertEqual(store.billing.offers.map(\.id), StoreProduct.all.map(\.id), "annual first (D-033)")
    }

    // MARK: purchase

    func testAPurchaseIsSubmittedOnceWithTheAccountTokenAndFinishedOnlyAfterTheServerApplies() async throws {
        let store = billing(FakeVerifier(.applied), FakeAccount())
        await store.purchase(.personal, .year)

        let sent = await store.verifier.received
        XCTAssertEqual(sent.count, 1)
        let first = try XCTUnwrap(sent.first)
        XCTAssertEqual(first.report.productId, "com.todelora.subscription.personal.year")
        XCTAssertEqual(first.report.appAccountToken, StoreAccountToken.make(accountId: store.account.id))
        XCTAssertEqual(first.tenant, store.account.tenant)
        XCTAssertFalse(first.report.revoked)
        XCTAssertEqual(first.report.environment, "Xcode")
        XCTAssertEqual(first.report.signedTransaction.split(separator: ".").count, 3, "the App Store's JWS goes to the server")
        XCTAssertTrue(first.unfinishedWhenSubmitted, "not finished before the server answered")
        let unfinished = await unfinishedIds()
        XCTAssertFalse(unfinished.contains(first.report.transactionId), "finished after the server applied it")
        XCTAssertEqual(store.billing.message, StorePurchaseMessage.text(for: .applied))
        XCTAssertEqual(store.account.refreshes, 1, "entitlements are reloaded from the server")
    }

    func testWhileTheServerIsNotReadyThePurchaseStaysUnfinishedAndIsDeliveredAgainAtTheNextLaunch() async throws {
        let account = FakeAccount()
        let first = billing(FakeVerifier(.notReady), account)
        await first.purchase(.family, .month, entitlements: account.freeSpace(type: "family"))
        let id = try await unwrap(first.verifier.received.first?.report.transactionId)
        let unfinished = await unfinishedIds()
        XCTAssertTrue(unfinished.contains(id))
        XCTAssertEqual(first.billing.message, StorePurchaseMessage.text(for: .notReady))
        XCTAssertEqual(account.refreshes, 0)

        // Next launch: the server can verify now.
        let next = billing(FakeVerifier(.applied), account)
        next.billing.start()
        try await waitFor("the unfinished purchase is submitted again") { await next.verifier.received.map(\.report.transactionId) == [id] }
        try await waitFor("and finished once applied") { !(await unfinishedIds()).contains(id) }
    }

    func testAPendingAnswerKeepsTheTransactionUnfinished() async throws {
        let store = billing(FakeVerifier(.pending), FakeAccount())
        await store.purchase(.personal, .month)
        let id = try await unwrap(store.verifier.received.first?.report.transactionId)
        let unfinished = await unfinishedIds()
        XCTAssertTrue(unfinished.contains(id))
        XCTAssertEqual(store.account.refreshes, 0)
    }

    func testARejectedTransactionIsFinishedAndUnlocksNothing() async throws {
        let store = billing(FakeVerifier(.rejected(reason: "APP_STORE_TRANSACTION_INVALID")), FakeAccount())
        await store.purchase(.personal, .year)
        let id = try await unwrap(store.verifier.received.first?.report.transactionId)
        let unfinished = await unfinishedIds()
        XCTAssertFalse(unfinished.contains(id))
        XCTAssertEqual(store.account.refreshes, 0)
        XCTAssertEqual(store.billing.message, StorePurchaseMessage.text(for: .rejected(reason: "")))
    }

    // MARK: lifecycle

    func testARenewalReachesTheServerAsANewTransactionOfTheSameSubscription() async throws {
        let store = billing(FakeVerifier(.applied), FakeAccount())
        store.billing.start()
        await store.purchase(.personal, .month)
        let bought = try await unwrap(store.verifier.received.first?.report)

        try session.forceRenewalOfSubscription(productIdentifier: bought.productId)
        try await waitFor("the renewal is submitted") { await store.verifier.received.count == 2 }
        let sent = await store.verifier.received
        let renewal = sent[1].report
        XCTAssertNotEqual(renewal.transactionId, bought.transactionId)
        XCTAssertEqual(renewal.originalTransactionId, bought.originalTransactionId)
        XCTAssertEqual(renewal.productId, bought.productId)
        XCTAssertEqual(renewal.appAccountToken, bought.appAccountToken)
        XCTAssertFalse(renewal.revoked)
        XCTAssertEqual(sent.filter { $0.report.transactionId == bought.transactionId }.count, 1, "the purchase is not submitted twice")
        try await waitFor("the renewal is finished") { !(await unfinishedIds()).contains(renewal.transactionId) }
    }

    func testExpiryIsNotDecidedOnTheDevice() async throws {
        let store = billing(FakeVerifier(.applied), FakeAccount())
        store.billing.start()
        await store.purchase(.personal, .month)
        let bought = try await unwrap(store.verifier.received.first?.report)

        try session.expireSubscription(productIdentifier: bought.productId)
        try await waitFor("the subscription is no longer a current entitlement") { await currentEntitlementIds().isEmpty }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        // The server learns about expiry from the App Store (Server Notifications); the app sends and unlocks nothing.
        let sent = await store.verifier.received
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(store.account.refreshes, 1)
        XCTAssertEqual(store.billing.eligibility(), .available(.personal), "the plan state comes only from the server's entitlements")
    }

    func testARefundReachesTheServerAsARevokedTransaction() async throws {
        let store = billing(FakeVerifier(.applied), FakeAccount())
        store.billing.start()
        await store.purchase(.personal, .year)
        let bought = try await unwrap(store.verifier.received.first?.report)

        try session.refundTransaction(identifier: UInt(try XCTUnwrap(UInt64(bought.transactionId))))
        try await waitFor("the refund is submitted") { await store.verifier.received.count == 2 }
        let refund = await store.verifier.received[1].report
        XCTAssertEqual(refund.transactionId, bought.transactionId)
        XCTAssertTrue(refund.revoked)
        XCTAssertEqual(refund.appAccountToken, bought.appAccountToken)
        try await Task.sleep(nanoseconds: 500_000_000)
        let count = await store.verifier.received.count
        XCTAssertEqual(count, 2, "the revocation is submitted once")
    }

    func testAskToBuyIsPendingUntilApprovedThenSubmitted() async throws {
        session.askToBuyEnabled = true
        let store = billing(FakeVerifier(.applied), FakeAccount())
        store.billing.start()
        await store.purchase(.personal, .year)
        XCTAssertEqual(store.billing.message, StorePurchaseMessage.text(for: .pending))
        let none = await store.verifier.received
        XCTAssertTrue(none.isEmpty, "nothing to verify while the purchase waits for approval")

        let waiting = try XCTUnwrap(session.allTransactions().first(where: { $0.pendingAskToBuyConfirmation }))
        let seen = UpdatesProbe()
        try session.approveAskToBuyTransaction(identifier: waiting.identifier)
        // A running app hears of the approval through Transaction.updates; if StoreKit Testing does not deliver it
        // there, the app settles it from Transaction.unfinished at its next launch. Either way it reaches the server.
        var submitted = await settle(within: 10) { await store.verifier.received.count == 1 }
        var by = store
        var diagnosis = ""
        if !submitted {
            let updates1 = await seen.ids, unfinished1 = await allUnfinished()
            diagnosis = "running app got nothing in 10 s; updates \(updates1); unfinished \(unfinished1); "
            by = billing(FakeVerifier(.applied), store.account)
            by.billing.start()
            submitted = await settle(within: 20) { await by.verifier.received.count == 1 }
            let sessionState = session.allTransactions().map { "\($0.identifier) \($0.productIdentifier) pending=\($0.pendingAskToBuyConfirmation) state=\($0.state.rawValue)" }
            let updates2 = await seen.ids, unfinished2 = await allUnfinished()
            diagnosis += "next launch submitted=\(submitted); updates \(updates2); unfinished \(unfinished2); session \(sessionState); message \(store.billing.message ?? "-")"
        }
        seen.stop()
        print("STOREKIT-NOTE Ask to Buy approval submitted=\(submitted) by \(by.verifier === store.verifier ? "the running app (Transaction.updates)" : "the next launch (Transaction.unfinished)"). \(diagnosis)")
        XCTAssertTrue(submitted, "the approved purchase reaches the server. " + diagnosis)
        let sent = await by.verifier.received
        let report = try XCTUnwrap(sent.first?.report)
        XCTAssertEqual(report.appAccountToken, StoreAccountToken.make(accountId: store.account.id))
        try await waitFor("and finished") { !(await unfinishedIds()).contains(report.transactionId) }
    }

    // MARK: restore, account binding, replay

    func testRestoreOnANewDeviceSubmitsTheSubscriptionAgainAndDuplicatesAreIgnored() async throws {
        let account = FakeAccount()
        let bought = billing(FakeVerifier(.applied), account)
        await bought.purchase(.personal, .year)
        let id = try await unwrap(bought.verifier.received.first?.report.transactionId)

        let other = billing(FakeVerifier(.applied), account) // same account, a fresh run (another device)
        await other.billing.restore()
        var sent = await other.verifier.received
        XCTAssertEqual(sent.map(\.report.transactionId), [id])
        XCTAssertEqual(other.billing.message, StorePurchaseMessage.text(for: .applied))

        await other.billing.restore() // replay in the same run
        sent = await other.verifier.received
        XCTAssertEqual(sent.count, 1, "a transaction already settled in this run is not submitted again")
        await bought.billing.restore()
        sent = await bought.verifier.received
        XCTAssertEqual(sent.count, 1)
    }

    func testATransactionBoundToAnotherAccountIsNeverSubmitted() async throws {
        let owner = FakeAccount(id: "account-a")
        let bought = billing(FakeVerifier(.notReady), owner)
        await bought.purchase(.personal, .year)
        let id = try await unwrap(bought.verifier.received.first?.report.transactionId)

        // Someone else signs in on the same Apple ID.
        let someoneElse = FakeAccount(id: "account-b")
        let theirs = billing(FakeVerifier(.applied), someoneElse)
        theirs.billing.start()
        await theirs.billing.restore()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let sent = await theirs.verifier.received
        XCTAssertTrue(sent.isEmpty, "never applied to another account")
        XCTAssertEqual(someoneElse.refreshes, 0)
        let unfinished = await unfinishedIds()
        XCTAssertTrue(unfinished.contains(id), "left for the account that bought it")

        // The account that bought it settles it at its next launch.
        let back = billing(FakeVerifier(.applied), owner)
        back.billing.start()
        try await waitFor("the buyer's next launch submits it") { await back.verifier.received.map(\.report.transactionId) == [id] }
        try await waitFor("and finishes it") { !(await unfinishedIds()).contains(id) }
    }

    // MARK: helpers

    @MainActor
    private struct Store {
        let billing: AppStoreBilling
        let verifier: FakeVerifier
        let account: FakeAccount

        func purchase(_ plan: StorePlan, _ cadence: StoreCadence, entitlements: JSONObject? = nil) async {
            if let entitlements { account.entitlements = entitlements }
            await billing.load()
            guard let offer = billing.offers(for: plan).first(where: { $0.product.cadence == cadence }) else {
                XCTFail("no offer for \(plan) \(cadence); eligibility \(billing.eligibility())"); return
            }
            await billing.purchase(offer)
        }
    }

    private var stores: [Store] = [] // keeps every fake account alive for the whole test (AppStoreBilling holds it weakly)

    private func billing(_ verifier: FakeVerifier, _ account: FakeAccount) -> Store {
        let billing = AppStoreBilling(enabled: true, verifier: verifier)
        billing.app = account
        let store = Store(billing: billing, verifier: verifier, account: account)
        stores.append(store)
        return store
    }

    private func settle(within seconds: TimeInterval, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    // 60 s: on a busy CI simulator StoreKit Testing has delivered refunds, expiry and approvals after more than 20 s
    // (main run 49733987060). A condition that never holds still fails, only later.
    private func waitFor(_ what: String, timeout: TimeInterval = 60, _ condition: () async -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("timed out: \(what)")
        throw CancellationError()
    }

    private func unwrap<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, file: file, line: line)
    }
}

func unfinishedIds() async -> Set<String> {
    var ids: Set<String> = []
    for await result in Transaction.unfinished { if case .verified(let tx) = result { ids.insert(String(tx.id)) } }
    return ids
}

/// Every unfinished transaction, verified or not, with its account token (diagnostics).
func allUnfinished() async -> [String] {
    var out: [String] = []
    for await r in Transaction.unfinished {
        switch r {
        case .verified(let t): out.append("\(t.id) token=\(t.appAccountToken?.uuidString.prefix(8) ?? "nil") revoked=\(t.revocationDate != nil)")
        case .unverified(let t, let e): out.append("UNVERIFIED \(t.id) \(e)")
        }
    }
    return out
}

func currentEntitlementIds() async -> Set<String> {
    var ids: Set<String> = []
    for await result in Transaction.currentEntitlements { if case .verified(let tx) = result { ids.insert(String(tx.id)) } }
    return ids
}

/// The signed-in owner of a free space, as the server's entitlements describe it.
@MainActor
final class FakeAccount: StoreBillingAccount {
    let id: String
    let tenant: String
    var entitlements: JSONObject
    private(set) var refreshes = 0

    init(id: String = "account-a") {
        self.id = id
        tenant = "tenant-of-" + id
        entitlements = [:]
        entitlements = freeSpace(type: "personal")
    }

    func freeSpace(type: String) -> JSONObject {
        ["plan": .string("free"), "subscription_status": .string("none"), "entitlement_state": .string("inactive"),
         "space_type": .string(type), "entitlements": .array(["billing.manage", "workspace.manage"].map(JSONValue.string))]
    }

    var storeSignedIn: Bool { true }
    var storeAccountId: String? { id }
    var storeEntitlements: JSONObject? { entitlements }
    var storeTenant: String? { tenant }
    func storeRefreshAccount() async { refreshes += 1 } // the client never changes its own entitlements
}

/// A server that can verify App Store transactions, records what it receives and answers as told.
actor FakeVerifier: StoreVerifier {
    struct Received: Sendable {
        let report: StoreTransactionReport
        let tenant: String
        let unfinishedWhenSubmitted: Bool
    }

    private let answer: StoreVerification
    private(set) var received: [Received] = []

    init(_ answer: StoreVerification) { self.answer = answer }

    func isReady() async -> Bool { true }

    func submit(_ report: StoreTransactionReport, tenant: String) async -> StoreVerification {
        let unfinished = await unfinishedIds().contains(report.transactionId)
        received.append(Received(report: report, tenant: tenant, unfinishedWhenSubmitted: unfinished))
        return answer
    }
}

/// Records which transactions Transaction.updates delivers to any listener (diagnostics for Ask to Buy).
final class UpdatesProbe: @unchecked Sendable {
    private actor Box { var ids: [String] = []; func add(_ id: String) { ids.append(id) } }
    private let box = Box()
    private var task: Task<Void, Never>?

    init() {
        let box = self.box
        task = Task {
            for await r in Transaction.updates {
                switch r {
                case .verified(let t): await box.add("\(t.id) token=\(t.appAccountToken?.uuidString.prefix(8) ?? "nil")")
                case .unverified(let t, let e): await box.add("UNVERIFIED \(t.id) \(e)")
                }
            }
        }
    }

    var ids: [String] { get async { await box.ids } }
    func stop() { task?.cancel() }
}
