import Foundation

/// The published plan catalog (`GET /v1/billing/plans`, public): the approved prices (D-026, AL1-SPEC-0023 §3 and
/// AL1-SPEC-0010 §8) shown read only. Annual first, monthly as the plain alternative, no savings wording (D-033); plans
/// that cannot be bought yet are said to be "Not available yet" (AL1-SPEC-0028 V09/V10, D-045 free-first launch).
public struct PlanCatalog: Sendable, Equatable {
    public struct Price: Sendable, Equatable {
        public let interval: String // "month" or "year"
        public let cents: Int
    }

    public struct Plan: Sendable, Equatable, Identifiable {
        public let code: String
        public let name: String
        public let description: String
        public let currency: String
        public let priceStatus: String
        /// Every recurring variant, annual first, then monthly (D-033). Empty for free plans.
        public let prices: [Price]
        /// The server says this plan can be bought now (`checkout_available` on the plan; false for every paid plan
        /// until payments open).
        public let checkoutAvailable: Bool
        public var id: String { code }

        init(_ o: JSONObject, currency fallback: String) {
            code = o.string("code") ?? o.string("id") ?? ""
            name = o.string("name") ?? code.capitalized
            description = o.string("description") ?? ""
            currency = o.string("currency") ?? fallback
            priceStatus = o.string("price_status") ?? "approved"
            var list = (o.array("prices") ?? []).compactMap(\.object).compactMap { p -> Price? in
                guard let i = p.string("interval"), ["month", "year"].contains(i), let c = p.int("price_cents"), c >= 0 else { return nil }
                return Price(interval: i, cents: Int(c))
            }
            // Servers that predate monthly billing: the single price and its interval.
            if list.isEmpty, let c = o.int("price_cents"), c > 0, let i = o.string("interval"), ["month", "year"].contains(i) {
                list = [Price(interval: i, cents: Int(c))]
            }
            prices = list.sorted { ($0.interval == "year" ? 0 : 1) < ($1.interval == "year" ? 0 : 1) }
            checkoutAvailable = o.bool("checkout_available") ?? false
        }

        /// No price at all: usable today without paying.
        public var isFree: Bool { prices.isEmpty || prices.allSatisfy { $0.cents == 0 } }

        /// Usable now: free, or paid and open for purchase. Everything else is a future plan.
        public var availableNow: Bool { isFree || checkoutAvailable }

        /// The price line: "Free", "€30 a year or €5 a month", or "Price not yet available" until the owner approves it.
        /// The actual total and billing frequency only: never a saving, badge or sale word (D-033).
        public func priceText(locale: Locale = .current) -> String {
            if priceStatus == "pending_approval" { return "Price not yet available" }
            if isFree { return "Free" }
            return prices.map { PlanCatalog.format(cents: $0.cents, currency: currency, locale: locale) + ($0.interval == "month" ? " a month" : " a year") }
                .joined(separator: " or ")
        }
    }

    public let plans: [Plan]
    public let checkoutAvailable: Bool
    public let pricingVersion: String?

    public init(_ o: JSONObject) {
        let currency = o.string("currency") ?? "EUR"
        plans = (o.array("plans") ?? []).compactMap(\.object).map { Plan($0, currency: currency) }.filter { !$0.code.isEmpty }
        checkoutAvailable = o.bool("checkout_available") ?? false
        pricingVersion = o.string("pricing_version")
    }

    /// A price in minor units with the catalog's currency: whole amounts without decimals ("€5"), others with two.
    public static func format(cents: Int, currency: String, locale: Locale = .current) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = locale
        f.currencyCode = currency
        f.minimumFractionDigits = cents % 100 == 0 ? 0 : 2
        f.maximumFractionDigits = cents % 100 == 0 ? 0 : 2
        return f.string(from: NSNumber(value: Double(cents) / 100)) ?? "\(currency) \(cents / 100)"
    }

    /// Plans usable today, then plans that cannot be bought yet, each in catalog order.
    public var availableNow: [Plan] { plans.filter(\.availableNow) }
    public var comingLater: [Plan] { plans.filter { !$0.availableNow } }

    /// What the app says about buying (always: nothing can be bought here).
    public static let notForSale = "Payments are not open yet; plans can't be bought in the app."
    /// Headings and labels of the plans list (AL1-SPEC-0028 V10): available options apart from future plans.
    public static let availableHeading = "Available now"
    public static let comingLaterHeading = "Coming later — not available yet"
    public static let notAvailableYet = "Not available yet"
    /// Future prices are labelled as planned and VAT-inclusive where applicable (V10).
    public static func plannedPrice(_ text: String) -> String { "Planned price: " + text }
    public static let pricesFootnote = "Planned prices include VAT where applicable. Paid plans can't be bought yet; nothing is charged."
}
