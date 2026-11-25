import Foundation
import StoreKit
import Observation

public enum ProProductIDs {
    public static let lifetime = "com.giantmushroom.cinera.pro"
    public static let all = [lifetime]
}

/// One-time "Cinera Pro" unlock via StoreKit 2. Caches the last known
/// entitlement so Pro features don't flicker offline.
@MainActor
@Observable
public final class ProStore {
    public static let shared = ProStore()

    public private(set) var isPro: Bool
    public private(set) var product: Product?
    public private(set) var purchaseInFlight = false
    public var lastError: String?

    private static let cacheKey = "cinera.pro.isPro"
    private static let simulateKey = "cinera.pro.simulate"

    #if DEBUG
    /// Debug-only switch to test Pro features on cabled builds.
    public var simulatePro: Bool = UserDefaults.standard.bool(forKey: ProStore.simulateKey) {
        didSet {
            UserDefaults.standard.set(simulatePro, forKey: Self.simulateKey)
            isPro = realIsPro || simulatePro
        }
    }
    @ObservationIgnored private var realIsPro = false
    #endif

    @ObservationIgnored private var updates: Task<Void, Never>?

    private init() {
        isPro = UserDefaults.standard.bool(forKey: Self.cacheKey)
        #if DEBUG
        realIsPro = isPro
        isPro = realIsPro || UserDefaults.standard.bool(forKey: Self.simulateKey)
        #endif
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let tx) = result {
                    await tx.finish()
                    await self?.recompute()
                }
            }
        }
        Task { await refresh() }
    }

    public func refresh() async {
        do {
            product = try await Product.products(for: ProProductIDs.all).first
        } catch {
            lastError = error.localizedDescription
        }
        await recompute()
    }

    public func recompute() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let tx) = result, ProProductIDs.all.contains(tx.productID), tx.revocationDate == nil {
                owned = true
            }
        }
        set(owned)
    }

    public func purchase() async {
        guard let product else {
            lastError = "Couldn't reach the App Store. Try again in a moment."
            await refresh()
            return
        }
        purchaseInFlight = true
        defer { purchaseInFlight = false }
        do {
            if case .success(let v) = try await product.purchase(), case .verified(let tx) = v {
                await tx.finish()
                set(true)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func restore() async {
        purchaseInFlight = true
        defer { purchaseInFlight = false }
        do {
            try await AppStore.sync()
            await recompute()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func set(_ value: Bool) {
        UserDefaults.standard.set(value, forKey: Self.cacheKey)
        #if DEBUG
        realIsPro = value
        isPro = value || simulatePro
        #else
        isPro = value
        #endif
    }
}

/// What Pro unlocks, shown on the paywall.
public struct ProFeature: Identifiable, Sendable {
    public let id: String
    public let icon: String
    public let title: String
    public let detail: String

    public static let all: [ProFeature] = [
        ProFeature(id: "libraries", icon: "rectangle.stack.badge.minus", title: "Hide Libraries",
                   detail: "Keep home videos, kids' shows or anything else out of view."),
        ProFeature(id: "smartsync", icon: "arrow.triangle.2.circlepath", title: "Smart Sync",
                   detail: "Keep the next episodes of a show downloaded automatically, and clear watched ones."),
        ProFeature(id: "themes", icon: "paintpalette", title: "Accent Colours",
                   detail: "Make Cinera yours with a choice of accent colours."),
        ProFeature(id: "future", icon: "sparkles", title: "Everything Coming Next",
                   detail: "New Pro features arrive free. No subscription, ever."),
    ]
}
