import SwiftUI

/// Home while the first load after sign-in runs with nothing in memory
/// (`HomeFirstRun.showsSkeleton`): placeholders in the shapes of the real
/// blocks instead of the demo — the demo read as «you have no accounts» to a
/// returning user whose data was still on its way.

/// The account card's place: a bank-card-shaped content card with
/// placeholder bars, softly pulsing (static with Reduce Motion).
struct HomeAccountSkeletonCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        BankCardProportionLayout(aspect: AccountCoverCrop.cardAspect) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .frame(width: 40, height: 40)
                    Capsule().frame(width: 120, height: 14)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                Capsule().frame(width: 170, height: 28)
                Capsule().frame(width: 110, height: 12)
            }
            .foregroundStyle(Color(.tertiarySystemFill))
            .akifiCard()
        }
        .opacity(dimmed ? 0.55 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dimmed = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "common.loading"))
    }
}

private struct HomeFirstLoadPlaceholder: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .redacted(reason: isActive ? .placeholder : [])
            // Placeholders aren't buttons.
            .allowsHitTesting(!isActive)
            .animation(.easeOut(duration: 0.3), value: isActive)
    }
}

extension View {
    /// Redacted, untappable placeholders while `isActive` (Home's first
    /// load, see `HomeFirstRun.showsSkeleton`).
    func homeFirstLoadPlaceholder(_ isActive: Bool) -> some View {
        modifier(HomeFirstLoadPlaceholder(isActive: isActive))
    }
}
