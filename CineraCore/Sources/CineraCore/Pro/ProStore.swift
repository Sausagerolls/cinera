import Foundation
import StoreKit
import Observation

public enum ProProductIDs {
    public static let lifetime = "com.giantmushroom.cinera.pro"
    /// Same unlock at a lower price, offered to Bolera Pro owners.
    public static let boleraOwner = "com.giantmushroom.cinera.pro.bolera"
    public static let all = [lifetime, boleraOwner]
}

/// One-time "Cinera Pro" unlock via StoreKit 2. Caches the last known
/// entitlement so Pro features don't flicker offline.
@MainActor
@Observable
public final class ProStore {
    public static let shared = ProStore()

    public private(set) var isPro: Bool
    public private(set) var products: [Product] = []
    /// The user owns Bolera Pro (on any of their devices).
    public private(set) var ownsBoleraPro = ProLink.owns(.bolera)

    /// The regular-price unlock.
    public var fullPriceProduct: Product? { products.first { $0.id == ProProductIDs.lifetime } }
    /// What the paywall sells: the Bolera owner price when it applies.
    public var product: Product? {
        if ownsBoleraPro, let p = products.first(where: { $0.id == ProProductIDs.boleraOwner }) { return p }
        return fullPriceProduct
    }
    /// The paywall is showing the discounted price.
    public var hasBoleraDiscount: Bool {
        #if DEBUG
        if let m = Self.previewMode { return m == "bolera" }
        #endif
        return product?.id == ProProductIDs.boleraOwner
    }

    /// Bolera Pro is owned but the App Store didn't return the discounted
    /// product (not created yet, or not ready in App Store Connect).
    public var discountProductMissing: Bool {
        ownsBoleraPro && !products.isEmpty && !products.contains { $0.id == ProProductIDs.boleraOwner }
    }

    /// Price on the paywall's buy button.
    public var displayPrice: String? {
        #if DEBUG
        if let m = Self.previewMode { return m == "bolera" ? "£2.99" : "£4.99" }
        #endif
        return product?.displayPrice
    }
    /// The regular price (shown struck through with the discount).
    public var fullDisplayPrice: String? {
        #if DEBUG
        if Self.previewMode != nil { return "£4.99" }
        #endif
        return fullPriceProduct?.displayPrice
    }

    #if DEBUG
    /// `-paywallPreview regular|bolera`: paywall with App Store prices,
    /// for App Store Connect review screenshots (simulators have no store).
    public static let previewMode = UserDefaults.standard.string(forKey: "paywallPreview")
    #endif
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
    /// Debug-only: show the Bolera Pro owner price.
    public var simulateBoleraOwner: Bool = UserDefaults.standard.bool(forKey: "cinera.pro.simulateBolera") {
        didSet {
            UserDefaults.standard.set(simulateBoleraOwner, forKey: "cinera.pro.simulateBolera")
            recheckDiscount()
        }
    }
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
                    if tx.revocationDate != nil, ProProductIDs.all.contains(tx.productID) { ProLink.remove(.cinera) }
                    await self?.recompute()
                }
            }
        }
        Task { await refresh() }
    }

    /// Looks again for Bolera Pro (cheap; call when the paywall opens).
    public func recheckDiscount() {
        ownsBoleraPro = ProLink.owns(.bolera)
        #if DEBUG
        if simulateBoleraOwner { ownsBoleraPro = true }
        #endif
    }

    public func refresh() async {
        recheckDiscount()
        do {
            products = try await Product.products(for: ProProductIDs.all)
            DebugLog.write("[Pro] loaded products: \(products.map { "\($0.id) \($0.displayPrice)" }.joined(separator: ", ")); Bolera Pro owner: \(ownsBoleraPro)")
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
                // Let Bolera see Cinera Pro (for its own discount).
                ProLink.publish(.cinera, transaction: tx, jws: result.jwsRepresentation)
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
                ProLink.publish(.cinera, transaction: tx, jws: v.jwsRepresentation)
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
