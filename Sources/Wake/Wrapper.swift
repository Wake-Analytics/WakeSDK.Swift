import Foundation

/// The package uploads name as the one the app installed: this SDK, or a package wrapping it,
/// like React Native's, whose JavaScript hands each event to this SDK.
final class PackageIdentity: @unchecked Sendable {
    static let shared = PackageIdentity()

    struct Current: Equatable, Sendable {
        let name: String
        let version: String
    }

    private let lock = NSLock()
    private var value = Current(name: Wake.sdk, version: Wake.sdkVersion)

    var current: Current {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ new: Current) {
        lock.lock(); defer { lock.unlock() }
        value = new
    }
}

/// For a package that wraps this SDK, like React Native's: it logs by name instead of through
/// the app's own types. An app calls the package, never these.
@_spi(Wrapper)
extension Wake {

    /// The wrapping package's name and version, which every upload carries in place of this
    /// SDK's. Call it before `start`.
    public static func setWrapper(name: String, version: String) {
        PackageIdentity.shared.set(.init(name: name, version: version))
    }

    /// Logs an event by its type, `interaction`, `view` or `system`, its name exactly as Wake
    /// stores it, and its labeled values, which are stored in snake_case. `starts` or `ends`
    /// takes an experience's key; a call takes one at most.
    public static func log(type: String, name: String, values: [String: Any] = [:], starts: String? = nil, ends: String? = nil) {
        guard let eventType = EventType(rawValue: type) else {
            Diag.error("`\(name)` has the type `\(type)`, which isn't interaction, view or system: not recorded")
            return
        }
        if starts != nil, ends != nil {
            Diag.error("`\(name)` starts and ends an experience, which a call can't do both of: logged without either")
        }
        let intent: ExperienceIntent? = switch (starts, ends) {
        case (let key?, nil): .start(key)
        case (nil, let key?): .end(key)
        default: nil
        }
        Core.shared.log(named: name, values: values, type: eventType, intent: intent)
    }

    /// The app's state as labeled values, which go on every event that carries state until
    /// the next call. Labels are stored in snake_case.
    public static func setState(_ values: [String: Any]) {
        Core.shared.setStateSnapshot(EventReader.readState(values: values))
    }

    /// Shows each message the SDK logs in the wrapping package's own console too, with its
    /// level, `error` or `debug`. It's called on whichever thread logged.
    public static func setLogHandler(_ handler: @escaping @Sendable (_ level: String, _ message: String) -> Void) {
        Diag.setForward { level, message in handler(level == .error ? "error" : "debug", message) }
    }

    /// Logs `$purchase` for a purchase a wrapping package knows by its transaction's ID and
    /// product, which it reads back from StoreKit. Returns once it's logged, or found not to be.
    ///
    /// StoreKit keeps a consumable's transaction only until it's finished, so a purchase is
    /// logged before the app finishes it.
    public static func purchase(transactionID: String, productID: String, starts: String? = nil, ends: String? = nil) async {
        if starts != nil, ends != nil {
            Diag.error("a purchase starts or ends an experience, not both: it's logged without either")
        }
        let intent: ExperienceIntent? = switch (starts, ends) {
        case (let key?, nil): .start(key)
        case (nil, let key?): .end(key)
        default: nil
        }
        #if canImport(StoreKit)
        guard let id = UInt64(transactionID) else {
            Diag.error("`\(transactionID)` isn't a StoreKit transaction ID: no purchase logged")
            return
        }
        guard let transaction = await verifiedTransaction(id: id, productID: productID) else {
            Diag.error("StoreKit has no verified transaction \(transactionID) of \(productID): no purchase logged. Log a purchase before finishing it")
            return
        }
        Core.shared.logPurchase(PurchaseFacts(transaction), intent: intent)
        #endif
    }
}

#if canImport(StoreKit)
import StoreKit

extension Wake {
    /// The product's latest transaction is the one just bought, unless something came after
    /// it, like a renewal. Then the unfinished ones, where a consumable waits, and last all.
    fileprivate static func verifiedTransaction(id: UInt64, productID: String) async -> Transaction? {
        if case .verified(let latest)? = await Transaction.latest(for: productID), latest.id == id {
            return latest
        }
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result, transaction.id == id { return transaction }
        }
        for await result in Transaction.all {
            if case .verified(let transaction) = result, transaction.id == id { return transaction }
        }
        return nil
    }
}
#endif
