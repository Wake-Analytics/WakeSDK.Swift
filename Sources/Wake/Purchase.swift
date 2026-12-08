import Foundation
import CryptoKit

/// What the SDK records about one purchase, read off its StoreKit transaction. Held apart
/// from StoreKit so it can be built and tested without one.
struct PurchaseFacts: Sendable, Equatable {
    let transactionID: String
    /// The first purchase in a subscription's chain of renewals, which Apple's later
    /// notifications about the subscription name.
    let originalTransactionID: String
    let productID: String
    /// consumable, non_consumable, auto_renewable or non_renewable.
    let productType: String
    /// What the buyer paid, in `currency`: zero for a free trial.
    let price: Double?
    /// ISO 4217 code, like EUR.
    let currency: String?
    /// introductory, promotional, code or win_back, and nil without an offer.
    let offer: String?
    let quantity: Int
    let purchaseDate: Date
    /// When the period a subscription's purchase paid for ends, a free trial's included; nil
    /// for anything that isn't a subscription.
    let expiresAt: Date?
    /// From the transaction's own environment, which is what decides whether money changed
    /// hands, not how the build was compiled.
    let isSandbox: Bool

    /// Derived from the transaction, so the same purchase logged twice has one ID, and
    /// beginning with the purchase's time like every other event ID.
    var eventID: String {
        let digest = Array(SHA256.hash(data: Data("purchase:\(transactionID)".utf8)))
        func word(_ offset: Int) -> UInt64 {
            digest[offset..<offset + 8].reduce(0) { $0 << 8 | UInt64($1) }
        }
        return TimeOrderedID.make(now: purchaseDate, random: (word(0), word(8)))
    }

    /// A JSON object string of the event's properties.
    var properties: String? {
        var values: [String: Any] = [
            "transaction_id": transactionID,
            "original_transaction_id": originalTransactionID,
            "product_id": productID,
            "product_type": productType,
            "quantity": quantity,
        ]
        if let price { values["price"] = price }
        if let currency { values["currency"] = currency }
        if let offer { values["offer"] = offer }
        if let expiresAt {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            values["expires_at"] = iso.string(from: expiresAt)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// The transactions this install has logged, so a purchase reported again, like once from
/// the buy flow and once from `Transaction.updates`, is logged once. Not thread-safe; `Core`
/// holds its lock.
struct LoggedTransactions {
    /// Enough for the purchases one install makes. The oldest drop off first.
    static let limit = 200

    private let store: KeyValueStore

    init(store: KeyValueStore) {
        self.store = store
    }

    /// Whether this is the first time it was seen, remembering it if so.
    func insert(_ transactionID: String) -> Bool {
        var ids = store.string(forKey: Keys.loggedTransactions)?
            .split(separator: ",").map(String.init) ?? []
        guard !ids.contains(transactionID) else { return false }
        ids.append(transactionID)
        store.set(ids.suffix(Self.limit).joined(separator: ","), forKey: Keys.loggedTransactions)
        return true
    }
}

#if canImport(StoreKit)
import StoreKit

extension Wake {

    /// Logs `$purchase` for a purchase made in the app, from its verified transaction.
    ///
    /// Call it once `product.purchase()` succeeds and the transaction is verified, never
    /// on the tap. The transaction gives what was bought, what the buyer paid in their own
    /// currency, and any offer, like a free trial at zero. Logging the same transaction
    /// again does nothing, and a refunded one isn't logged.
    public static func purchase(_ transaction: Transaction) {
        Core.shared.logPurchase(PurchaseFacts(transaction), intent: nil)
    }

    /// Logs `$purchase` and starts an experience with it, like setting up what was bought:
    /// `Wake.purchase(transaction, starts: WakeExperience.proSetup)`.
    public static func purchase<Experience: ExperienceKey>(_ transaction: Transaction, starts experience: Experience) {
        Core.shared.logPurchase(PurchaseFacts(transaction), intent: .start(experience.rawValue))
    }

    /// Logs `$purchase` and ends an experience with it, when the purchase is the last thing in
    /// it: `Wake.purchase(transaction, ends: WakeExperience.paywall)`. When something follows
    /// inside the experience, like a thank-you screen, log the purchase without `ends:` and end
    /// the experience where it really ends.
    public static func purchase<Experience: ExperienceKey>(_ transaction: Transaction, ends experience: Experience) {
        Core.shared.logPurchase(PurchaseFacts(transaction), intent: .end(experience.rawValue))
    }
}

extension PurchaseFacts {

    init?(_ transaction: Transaction) {
        guard transaction.revocationDate == nil else {
            Diag.debug("transaction \(transaction.id) was refunded, so no purchase is logged")
            return nil
        }
        self.init(
            transactionID: String(transaction.id),
            originalTransactionID: String(transaction.originalID),
            productID: transaction.productID,
            productType: Self.normalize(transaction.productType),
            price: transaction.price.map { NSDecimalNumber(decimal: $0).doubleValue },
            currency: transaction.currency?.identifier,
            offer: transaction.offerType.map(Self.normalize),
            quantity: transaction.purchasedQuantity,
            purchaseDate: transaction.purchaseDate,
            expiresAt: transaction.expirationDate,
            isSandbox: transaction.environment != .production
        )
    }

    static func normalize(_ type: Product.ProductType) -> String {
        switch type {
        case .consumable: return "consumable"
        case .nonConsumable: return "non_consumable"
        case .autoRenewable: return "auto_renewable"
        case .nonRenewable: return "non_renewable"
        default: return "unknown"
        }
    }

    static func normalize(_ offer: Transaction.OfferType) -> String {
        switch offer {
        case .introductory: return "introductory"
        case .promotional: return "promotional"
        case .code: return "code"
        default:
            if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *), offer == .winBack {
                return "win_back"
            }
            return "other"
        }
    }
}
#endif
