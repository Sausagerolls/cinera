import SwiftUI
import CineraCore

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    private var pro: ProStore { ProStore.shared }

    var body: some View {
        NavigationStack {
            ZStack {
                CineraBackground()
                RadialGradient(colors: [Color.cineraAccent.opacity(0.35), .clear], center: .top, startRadius: 0, endRadius: 420)
                    .ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 26) {
                        VStack(spacing: 12) {
                            AppGlyph(size: 92)
                            Text("Cinera Pro").font(.system(size: 36, weight: .heavy, design: .rounded))
                            Text("One purchase. Yours forever.").font(.headline).foregroundStyle(.secondary)
                        }
                        .padding(.top, 20)

                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(ProFeature.all) { f in
                                HStack(alignment: .top, spacing: 14) {
                                    Image(systemName: f.icon)
                                        .font(.title3)
                                        .foregroundStyle(Color.cineraAccent)
                                        .frame(width: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(f.title).font(.headline)
                                        Text(f.detail).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(22)
                        .cineraGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))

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
                                      busy: pro.purchaseInFlight, disabled: pro.displayPrice == nil) {
                            Task { await pro.purchase() }
                        }
                        Button("Restore Purchases") { Task { await pro.restore() } }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let e = pro.lastError {
                            Text(e).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                        }
                        Text("A one-time purchase, shared across your iPhone, iPad and Mac and with Family Sharing. No subscription.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
            }
        }
        .onChange(of: pro.isPro) { _, v in if v { dismiss() } }
        .task { await pro.refresh() }
    }
}
