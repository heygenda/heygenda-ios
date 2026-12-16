import Foundation
import HeyGendaKit
import Observation
import StoreKit

/// App Store subscriptions with StoreKit 2 (AL1-SPEC-0002, D-035, D-036: sandbox and DEV only). The rules live in
/// HeyGendaKit's StoreBilling.swift; this class only talks to StoreKit:
///
/// - loads the four products, shows them annual first (D-033) with the store's own prices;
/// - buys with the account's `appAccountToken`, hands every verified transaction to the server, and finishes it only
///   after the server's final answer (so nothing paid for is lost while the server cannot verify yet);
/// - listens to `Transaction.updates` for renewals, refunds, Ask to Buy and purchases made on other devices;
/// - restores (`AppStore.sync`) and sends people to the App Store to manage or cancel.
///
/// Nothing here unlocks a feature: the plan comes from the server's entitlements, which are reloaded after it applies a
/// purchase. Purchases are offered only when the build enables them and the server can verify them.
@MainActor
@Observable
public final class AppStoreBilling {
    public private(set) var offers: [StoreOffer] = []
    public private(set) var busy = false
    public var message: String?
    public private(set) var serverReady = false

    /// Who is signed in, the server's entitlements and the active space: the app model (a fake in the StoreKit tests).
    public weak var app: (any StoreBillingAccount)?
    let enabled: Bool
    let verifier: StoreVerifier
    private var ledger = StoreTransactionLedger()
    /// Submissions waiting for the server, by ledger key: the same transaction can arrive from the purchase, from
    /// `Transaction.updates` and from `Transaction.unfinished` at once; later arrivals wait for the first answer.
    private var inFlight: [String: Task<StoreVerification, Never>] = [:]
    private var products: [String: Product] = [:]
    private var updates: Task<Void, Never>?

    public init(enabled: Bool, verifier: StoreVerifier = ServerStoreVerifier()) {
        self.enabled = enabled
        self.verifier = verifier
    }

    /// Whether the plans screen may show purchase buttons at all.
    public var offered: Bool { enabled && serverReady }

    public func eligibility() -> StorePurchaseEligibility {
        StorePurchaseEligibility.decide(storeEnabled: offered, signedIn: app?.storeSignedIn ?? false, entitlements: app?.storeEntitlements)
    }

    /// At launch, when enabled: listen for transactions and settle any left unfinished from earlier runs.
    public func start() {
        guard enabled, updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates { await self?.handle(result) }
        }
        Task { [weak self] in
            guard let self else { return }
            serverReady = await verifier.isReady()
            for await result in Transaction.unfinished { await handle(result) }
        }
    }

    /// The plans screen: the products of the plan that fits the active space.
    public func load() async {
        guard enabled else { return }
        serverReady = await verifier.isReady()
        guard serverReady else { offers = []; return }
        do {
            let loaded = try await Product.products(for: StoreProduct.all.map(\.id))
            products = Dictionary(loaded.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            offers = StoreOffer.ordered(loaded.compactMap { p in
                StoreProduct(id: p.id).map { StoreOffer(product: $0, displayPrice: p.displayPrice) }
            })
        } catch {
            offers = []
            message = "The App Store can't be reached right now. Try again later."
        }
    }

    public func offers(for plan: StorePlan) -> [StoreOffer] { offers.filter { $0.product.plan == plan } }

    public func purchase(_ offer: StoreOffer) async {
        guard case .available(let plan) = eligibility(), plan == offer.product.plan,
              let product = products[offer.id], let accountId = app?.storeAccountId else { return }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase(options: [.appAccountToken(StoreAccountToken.make(accountId: accountId))]) {
            case .success(let result): message = StorePurchaseMessage.text(for: await handle(result))
            case .pending: message = StorePurchaseMessage.text(for: .pending)
            case .userCancelled: message = StorePurchaseMessage.cancelled
            @unknown default: message = StorePurchaseMessage.cancelled
            }
        } catch {
            message = "The purchase didn't go through. You have not been charged."
        }
    }

    /// Restore purchases: asks the App Store for this Apple ID's transactions and reports each to the server.
    public func restore() async {
        busy = true
        defer { busy = false }
        try? await AppStore.sync()
        var found = false
        for await result in Transaction.currentEntitlements {
            found = true
            message = StorePurchaseMessage.text(for: await handle(result))
        }
        if !found { message = StorePurchaseMessage.restoredNothing }
    }

    /// Where a subscription bought in the App Store is managed or cancelled (the store handles billing and refunds).
    public static let manageURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    @discardableResult
    func handle(_ result: VerificationResult<Transaction>) async -> StoreVerification {
        // StoreKit could not verify the signature: never sent to the server as if it were genuine.
        guard case .verified(let tx) = result else { return .rejected(reason: "UNVERIFIED") }
        let report = StoreTransactionReport(
            transactionId: String(tx.id), originalTransactionId: String(tx.originalID), productId: tx.productID,
            appAccountToken: tx.appAccountToken, environment: tx.environment.rawValue, signedTransaction: result.jwsRepresentation,
            revoked: tx.revocationDate != nil)
        let accountId = app?.storeSignedIn == true ? app?.storeAccountId : nil
        switch ledger.action(for: report, accountId: accountId) {
        case .ignoreDuplicate, .unknownProduct, .waitForSignIn, .belongsToAnotherAccount:
            return .notReady // left unfinished: settled later or by the account that bought it
        case .submit:
            let key = StoreTransactionLedger.key(report)
            if let running = inFlight[key] { return await running.value } // submitted once; this caller shares the answer
            guard let tenant = app?.storeTenant else { return .notReady }
            let verifier = verifier
            let submission = Task { await verifier.submit(report, tenant: tenant) }
            inFlight[key] = submission
            let verdict = await submission.value
            inFlight[key] = nil
            if ledger.record(verdict, for: report) { await tx.finish() }
            if verdict == .applied { await app?.storeRefreshAccount() }
            return verdict
        }
    }
}

/// What App Store billing reads from the app: the signed-in account, the server's entitlements for the active space,
/// and that space's tenant. Only the app model conforms in the apps; the StoreKit tests use a fake account.
@MainActor
public protocol StoreBillingAccount: AnyObject {
    var storeSignedIn: Bool { get }
    var storeAccountId: String? { get }
    var storeEntitlements: JSONObject? { get }
    var storeTenant: String? { get }
    /// Reload the server's entitlements after it applied a purchase.
    func storeRefreshAccount() async
}

extension AppModel: StoreBillingAccount {
    public var storeSignedIn: Bool { api.signedIn }
    public var storeAccountId: String? { api.session?.userId }
    public var storeEntitlements: JSONObject? { entitlements }
    public var storeTenant: String? { partitions.active.tenantId }
    public func storeRefreshAccount() async { await refreshAccount() }
}
