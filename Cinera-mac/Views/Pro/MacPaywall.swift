import SwiftUI
import CineraCore

struct MacPaywall: View {
    @Environment(\.dismiss) private var dismiss
    private var pro: ProStore { ProStore.shared }

    var body: some View {
        VStack(spacing: 22) {
            AppGlyph(size: 80)
            VStack(spacing: 4) {
                Text("Cinera Pro").font(.system(size: 32, weight: .heavy, design: .rounded))
                Text("One purchase. Yours forever.").foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(ProFeature.all) { f in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: f.icon).font(.title3).foregroundStyle(Color.cineraAccent).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title).font(.headline)
                            Text(f.detail).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(20)
            .cineraGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            #if DEBUG
            if pro.discountProductMissing {
                Text("Debug: Bolera Pro owner, but the App Store didn't return com.giantmushroom.cinera.pro.bolera. Create it in App Store Connect with every field filled in (status Ready to Submit), then wait a few minutes.")
                    .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            #endif
            if pro.hasBoleraDiscount {
                BoleraDiscountNote(fullPrice: pro.fullDisplayPrice)
            }
            PrimaryButton(title: pro.displayPrice.map { "Unlock for \($0)" } ?? "Loading…",
                          busy: pro.purchaseInFlight, disabled: pro.displayPrice == nil) { Task { await pro.purchase() } }
            HStack {
                Button("Restore Purchases") { Task { await pro.restore() } }.buttonStyle(.link)
                Spacer()
                Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let e = pro.lastError { Text(e).font(.caption).foregroundStyle(.red) }
            Text("Shared across your Mac, iPhone and iPad, and with Family Sharing. No subscription.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(30)
        .frame(width: 460)
        .background(CineraBackground())
        .onChange(of: pro.isPro) { _, v in if v { dismiss() } }
        .task { await pro.refresh() }
    }
}
