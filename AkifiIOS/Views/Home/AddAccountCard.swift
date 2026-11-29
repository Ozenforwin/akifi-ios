import SwiftUI

/// The empty glass card after the last account — one tap adds a new one
/// (Vladimir, 2026-11-29: «в колоду и список карт в конце добавь пустую
/// прозрачную карту … с возможностью добавить новый счёт»). The same
/// proportions as an account card; glass because it is a control, not
/// content. Also Home's empty state. No drawn sheen (no decorative
/// gradients, §4): Liquid Glass brings its own highlights.
struct AddAccountCard: View {
    let onAdd: () -> Void
    /// Behind the deck's front card: only «+ Новый счёт» in the strip.
    var peeking = false
    /// Whether the outline's running light plays: a perpetual animation,
    /// so only while the card is actually in view.
    var glows = true

    @ScaledMetric(relativeTo: .title3) private var tileSize: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var contentMinHeight: CGFloat = 158
    /// Accessibility text sizes: as tall as the content, like the account
    /// cards (`AccountCardView`).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let shape = RoundedRectangle(cornerRadius: CardStyle.Size.regular.cornerRadius, style: .continuous)

    #if DEBUG
    /// Screenshot harness: `-AkifiUIHarnessAddCard` opens the carousel /
    /// deck on this card.
    static var harnessStartsHere: Bool { ProcessInfo.processInfo.arguments.contains("-AkifiUIHarnessAddCard") }
    #else
    static let harnessStartsHere = false
    #endif

    nonisolated static func showsGlow(peeking: Bool, glows: Bool) -> Bool { !peeking && glows }

    var body: some View {
        BankCardProportionLayout(aspect: AccountCoverCrop.cardAspect, keepsProportion: !dynamicTypeSize.isAccessibilitySize) {
            content
                .padding(CardStyle.Size.regular.defaultPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .akifiGlass(in: shape, interactive: true)
                // The glass's own shadow spills past the shape; the
                // carousel clips to a rectangle, so the spill showed as
                // square corners (device, 2026-11-29). Clip to the card.
                .clipShape(shape)
                // Glass over the light grouped background all but
                // vanishes (simulator, 2026-11-29): an outline in the
                // text colour keeps the card's shape readable.
                .overlay { shape.strokeBorder(Color.primary.opacity(0.16), lineWidth: 1) }
                // A light running round the outline — an invitation.
                .overlay {
                    if AddAccountCard.showsGlow(peeking: peeking, glows: glows) {
                        RunningGlowBorder(shape: shape)
                    }
                }
                .contentShape(shape)
        }
        // A tap, not a Button: a Button fires when the finger lifts inside
        // it even after a swipe, so swiping on from this card opened the
        // new-account form (device, 2026-11-29). A tap gesture fails as
        // soon as the finger travels, and the carousel / deck swipe wins.
        .onTapGesture {
            HapticManager.light()
            onAdd()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(String(localized: "home.addAccount"))
        .accessibilityHint(String(localized: "home.addCard.subtitle"))
        .accessibilityAction { onAdd() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: tileSize, height: tileSize)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "account.new"))
                        .font(.headline)
                    Text(String(localized: "home.addCard.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "home.addCard.hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(String(localized: "home.addAccount"))
                    .font(.largeTitle.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? nil : contentMinHeight, alignment: .topLeading)
        .opacity(peeking ? 0 : 1)
        .overlay(alignment: .topLeading) {
            if peeking {
                Label(String(localized: "account.new"), systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, -6)
            }
        }
    }
}
