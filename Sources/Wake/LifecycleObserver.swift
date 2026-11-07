import Foundation

protocol AppLifecycleObserver: AnyObject, Sendable {
    var onForeground: (() -> Void)? { get set }
    var onBackground: (() -> Void)? { get set }
    func start()
    func stop()
    /// Runs `body` if the app is on screen right now, as opposed to launched in the
    /// background. A later foreground transition arrives through `onForeground`.
    func whenInForeground(_ body: @escaping () -> Void)
}

#if canImport(UIKit)
import UIKit
private let foregroundNotification = UIApplication.didBecomeActiveNotification
private let backgroundNotification = UIApplication.didEnterBackgroundNotification
#elseif canImport(AppKit)
import AppKit
private let foregroundNotification = NSApplication.didBecomeActiveNotification
private let backgroundNotification = NSApplication.didResignActiveNotification
#endif

final class SystemLifecycleObserver: AppLifecycleObserver, @unchecked Sendable {
    var onForeground: (() -> Void)?
    var onBackground: (() -> Void)?
    private var tokens: [NSObjectProtocol] = []

    func start() {
        #if canImport(UIKit) || canImport(AppKit)
        guard tokens.isEmpty else { return }
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: foregroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.onForeground?()
        })
        tokens.append(center.addObserver(forName: backgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.onBackground?()
        })
        #endif
    }

    func stop() {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
    }

    func whenInForeground(_ body: @escaping () -> Void) {
        let check = {
            let inBackground = MainActor.assumeIsolated { Self.isInBackground }
            if !inBackground { body() }
        }
        if Thread.isMainThread {
            check()
        } else {
            DispatchQueue.main.async(execute: check)
        }
    }

    @MainActor
    private static var isInBackground: Bool {
        #if canImport(UIKit)
        // `UIApplication.shared` doesn't compile in an app extension, which can link
        // this package. There it's nil here, and an extension counts as on screen.
        let app = (UIApplication.self as AnyObject).value(forKey: "sharedApplication") as? UIApplication
        return app?.applicationState == .background
        #elseif canImport(AppKit)
        return !NSApplication.shared.isActive
        #else
        return false
        #endif
    }
}
