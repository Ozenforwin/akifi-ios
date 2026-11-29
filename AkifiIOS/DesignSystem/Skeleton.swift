import SwiftUI

// MARK: - Loading placeholders («скелетоны»)
//
// A screen that loads its own data used to show its empty defaults as if
// they were the user's — «Уровень 1 · Новичок · 0 очков», a blank profile —
// until the request came back (device feedback 2026-11-29). While the
// FIRST load of a screen runs with nothing to show, its content is drawn in
// the shape of the real thing: text and images become soft grey bars that
// pulse (still with Reduce Motion), nothing is tappable, and VoiceOver
// hears «Загрузка». A refresh of data already on screen keeps the data.
//
// Usage: real views over sample values, redacted —
//
//     levelCard.akifiSkeleton(!viewModel.hasLoaded)
//
// and for a list with nothing in it yet, `AkifiSkeletonRows` in its place.

private struct AkifiSkeletonModifier: ViewModifier {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    func body(content: Content) -> some View {
        content
            .redacted(reason: isActive ? .placeholder : [])
            .opacity(isActive && dimmed ? 0.5 : 1)
            // Placeholders aren't buttons or fields.
            .allowsHitTesting(!isActive)
            .accessibilityHidden(isActive)
            .overlay {
                if isActive {
                    Color.clear
                        .accessibilityElement()
                        .accessibilityLabel(String(localized: "common.loading"))
                }
            }
            .animation(.easeOut(duration: 0.25), value: isActive)
            .onChange(of: isActive, initial: true) { _, active in
                if active, !reduceMotion {
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dimmed = true }
                } else {
                    // A plain animation replaces the repeating one.
                    withAnimation(.easeOut(duration: 0.2)) { dimmed = false }
                }
            }
    }
}

extension View {
    /// Redacted, pulsing, untappable placeholder while `isActive` — the
    /// first load of the screen runs and there is nothing real to show.
    /// The view keeps its identity: no state or `.task` inside restarts
    /// when the data arrives.
    func akifiSkeleton(_ isActive: Bool) -> some View {
        modifier(AkifiSkeletonModifier(isActive: isActive))
    }
}

/// A list's rows before its first load: an icon and two lines each, in a
/// content card (or plain, for a `List` section).
struct AkifiSkeletonRows: View {
    var count = 4
    /// Each row in its own `.akifiCard()` (a ScrollView of cards); false
    /// for rows that sit in a List or an existing card.
    var inCards = false

    var body: some View {
        VStack(spacing: inCards ? 12 : 16) {
            ForEach(0..<count, id: \.self) { index in
                row(index)
                    .modifier(CardIfNeeded(isOn: inCards))
            }
        }
        .akifiSkeleton(true)
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 12) {
            Circle()
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().frame(width: index.isMultiple(of: 2) ? 150 : 120, height: 12)
                Capsule().frame(width: index.isMultiple(of: 2) ? 90 : 110, height: 10)
            }
            Spacer(minLength: 0)
            Capsule().frame(width: 60, height: 12)
        }
        .foregroundStyle(Color(.tertiarySystemFill))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct CardIfNeeded: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn { content.akifiCard() } else { content }
        }
    }
}

/// When a screen shows its skeleton — pure, so view models state it once.
enum AkifiLoadState {
    /// Only while the first load runs (`hasLoaded` false) AND there is
    /// nothing real to show yet (no data in memory from the data store or
    /// a cache). A refresh of what is on screen keeps it; an empty result
    /// after the load is the screen's empty state, not a skeleton.
    static func showsSkeleton(hasLoaded: Bool, hasData: Bool) -> Bool {
        !hasLoaded && !hasData
    }
}
