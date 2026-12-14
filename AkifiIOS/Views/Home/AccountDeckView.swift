import SwiftUI

// MARK: - Setting

/// How Home shows the account cards (Settings → «Карты счетов»; Vladimir,
/// 2026-11-28: «оставить возможность выбирать вид карт — либо как сейчас,
/// только ещё анимацию добавить, либо колода»). A display preference of
/// this device, not synced.
enum AccountCardsStyle: String, CaseIterable, Identifiable, Sendable {
    /// One card at a time, swiped (`AccountCarouselView`).
    case carousel
    /// A stack like Wallet: the next cards peek out above the front one
    /// (`AccountDeckView`).
    case deck

    static let storageKey = "accountCardsStyle"

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .carousel: "settings.accountCards.carousel"
        case .deck: "settings.accountCards.deck"
        }
    }
}

// MARK: - Layout

/// Where each card of the deck sits — pure, unit-tested.
///
/// Collapsed: the selected account in front, the next `maxBehind` peeking
/// out above it, each a little narrower (depth); the rest wait unseen at
/// the back. Fanned out: every card, one strip each, the selected at the
/// bottom.
enum AccountDeckLayout {
    struct Slot: Equatable {
        /// 0 = the front card; 1 = right behind it; …
        let depth: Int
        /// Top of the card from the top of the deck.
        let y: CGFloat
        let scale: CGFloat
        let zIndex: Double
        let isVisible: Bool
    }

    /// How much of each card behind shows when collapsed — its one line.
    static let peek: CGFloat = 40
    /// How much of each card shows when fanned out — its header.
    static let fannedPeek: CGFloat = 76
    static let maxBehind = 2
    static let scaleStep: CGFloat = 0.05

    /// Steps forward from `selected` to `index`, wrapping around.
    static func depth(of index: Int, selected: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index - selected) % count + count) % count
    }

    static func behindCount(count: Int) -> Int {
        max(0, min(count - 1, maxBehind))
    }

    /// `peek` / `fannedPeek`: the strips' heights — the defaults, or taller
    /// with Dynamic Type (the strip's one line must fit; at AX3 «Savi…»
    /// was cut in half).
    static func slot(
        index: Int, selected: Int, count: Int, fanned: Bool,
        peek: CGFloat = AccountDeckLayout.peek, fannedPeek: CGFloat = AccountDeckLayout.fannedPeek
    ) -> Slot {
        let d = depth(of: index, selected: selected, count: count)
        let z = Double(count - d)
        if fanned {
            // Deepest at the top, the front card at the bottom.
            return Slot(depth: d, y: fannedPeek * CGFloat(count - 1 - d), scale: 1, zIndex: z, isVisible: true)
        }
        let behind = behindCount(count: count)
        if d == 0 {
            return Slot(depth: 0, y: peek * CGFloat(behind), scale: 1, zIndex: z, isVisible: true)
        }
        if d <= behind {
            return Slot(depth: d, y: peek * CGFloat(behind - d), scale: 1 - scaleStep * CGFloat(d), zIndex: z, isVisible: true)
        }
        // Waiting at the back, behind the farthest visible card.
        return Slot(depth: d, y: 0, scale: 1 - scaleStep * CGFloat(behind + 1), zIndex: z, isVisible: false)
    }

    /// Which of `slots` a finger at `y` touches: the topmost visible card
    /// whose strip (or body) is there. nil above the first one.
    static func topmost(atY y: CGFloat, slots: [Slot]) -> Int? {
        slots.indices
            .filter { slots[$0].isVisible && slots[$0].y <= y }
            .max { slots[$0].zIndex < slots[$1].zIndex }
    }
}

// MARK: - Deck

/// Home's account cards as a stack (`AccountCardsStyle.deck`). Swipe the
/// front card sideways to move through the accounts — it goes to the back
/// and the next one rises; tap a card peeking out behind to bring it
/// forward; «Все счета» fans the whole stack out. Same inputs as
/// `AccountCarouselView`.
struct AccountDeckView: View {
    let accounts: [Account]
    @Binding var selectedIndex: Int
    let balanceFor: (Account) -> Int64
    var onAddAccount: (() -> Void)?
    var onEditAccount: ((Account) -> Void)?
    var onShareAccount: ((Account) -> Void)?
    var onSetPrimary: ((Account) -> Void)?
    /// «Изменить порядок» in the card's menu; nil hides it.
    var onReorder: (() -> Void)?
    /// Told where each account's card is (`AccountReorderContainer`).
    var hitMap: AccountCardHitMap?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hiddenBalances: Set<String> = HiddenBalancesStore.get()
    @State private var isFanned = AccountDeckView.startsFanned

    #if DEBUG
    /// Screenshot harness: `-AkifiUIHarnessDeckFanned` opens the deck fanned out.
    static var startsFanned: Bool { ProcessInfo.processInfo.arguments.contains("-AkifiUIHarnessDeckFanned") }
    #else
    static let startsFanned = false
    #endif
    @State private var dragX: CGFloat = 0
    /// A swipe's touch-up must not press the eye under the finger, nor
    /// bring a card behind forward.
    @State private var tapGuard = CardSwipeTapGuard()
    @State private var cardWidth: CGFloat = 0
    /// The strips grow with Dynamic Type so their line of text fits.
    @ScaledMetric(relativeTo: .subheadline) private var peek: CGFloat = AccountDeckLayout.peek
    @ScaledMetric(relativeTo: .subheadline) private var fannedPeek: CGFloat = AccountDeckLayout.fannedPeek
    /// The glass «Новый счёт» card is in front (`selectedIndex` keeps the
    /// last account meanwhile).
    @State private var onAddCard = AddAccountCard.harnessStartsHere

    private var count: Int { accounts.count }
    private var selected: Int { count == 0 ? 0 : min(max(selectedIndex, 0), count - 1) }
    private var hasAddCard: Bool { onAddAccount != nil }
    /// The accounts, then the «Новый счёт» card.
    private var total: Int { count + (hasAddCard ? 1 : 0) }
    /// Position of the front card among `total`.
    private var front: Int { onAddCard && hasAddCard ? count : selected }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .top) {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                    card(index: index, slot: slot(index)) { peeking in
                        HomeAccountCard(
                            account: account,
                            balance: balanceFor(account),
                            hiddenBalances: $hiddenBalances,
                            onEditAccount: onEditAccount,
                            onShareAccount: onShareAccount,
                            onSetPrimary: onSetPrimary,
                            onReorder: onReorder,
                            peeking: peeking,
                            tapGuard: tapGuard
                        )
                    }
                }
                if hasAddCard {
                    card(index: count, slot: slot(count)) { peeking in
                        AddAccountCard(onAdd: { onAddAccount?() }, peeking: peeking)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }

            controls
        }
        .homeAccountsUpkeep(accounts)
        // An account chosen elsewhere (primary, a new one) leaves the
        // «Новый счёт» card.
        .onChange(of: selectedIndex) { _, _ in onAddCard = false }
        .onChange(of: accounts.count) { _, _ in onAddCard = false }
        .onChange(of: slots, initial: true) { _, _ in reportSlots() }
        .onChange(of: accounts.map(\.id)) { _, _ in reportSlots() }
        .onDisappear { hitMap?.slots = [] }
    }

    private var slots: [AccountDeckLayout.Slot] { (0..<total).map { slot($0) } }

    private func reportSlots() {
        hitMap?.slots = slots.enumerated().map { index, slot in
            (slot, index < count ? accounts[index].id : nil)
        }
    }

    private func slot(_ index: Int) -> AccountDeckLayout.Slot {
        AccountDeckLayout.slot(index: index, selected: front, count: total, fanned: isFanned, peek: peek, fannedPeek: fannedPeek)
    }

    /// Item `index` of the deck (`count` = the «Новый счёт» card).
    private func title(of index: Int) -> String {
        index < count ? accounts[index].name : String(localized: "account.new")
    }

    // MARK: Cards

    @ViewBuilder
    private func card<Content: View>(index: Int, slot: AccountDeckLayout.Slot, @ViewBuilder content: (Bool) -> Content) -> some View {
        let isFront = slot.depth == 0
        content(!isFront && !isFanned)
        // The cards behind are pictures to tap, not controls.
        .allowsHitTesting(isFront)
        .accessibilityHidden(!isFront)
        .overlay(alignment: .top) {
            if !isFront && slot.isVisible {
                bringForwardButton(title: title(of: index), index: index)
            }
        }
        .scaleEffect(slot.scale, anchor: .top)
        .padding(.top, slot.y)
        .offset(x: isFront ? dragX : 0)
        .rotationEffect(.degrees(isFront && !reduceMotion ? Double(dragX / max(cardWidth, 1)) * 6 : 0), anchor: .bottom)
        .opacity(slot.isVisible ? 1 : 0)
        .zIndex(slot.zIndex)
        // Sideways only — a UIKit pan that never starts on a vertical
        // movement (the scroll view keeps it), and a drag the system
        // cancels springs back (UX audit, 2026-11-29).
        .gesture(HorizontalPanGesture(isEnabled: isFront && total > 1 && !isFanned) { dx in
            tapGuard.dragChanged()
            dragX = dx
        } onEnded: { end in
            tapGuard.dragEnded()
            finishSwipe(end)
        })
    }

    /// The visible strip of a card behind: one tap brings it forward.
    private func bringForwardButton(title: String, index: Int) -> some View {
        Button {
            guard tapGuard.allowsTap() else { return }
            bringForward(index)
        } label: {
            Color.clear
                .frame(height: isFanned ? fannedPeek : peek)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityHint(String(localized: "home.deck.bringForward.hint"))
    }

    /// The front card was let go (or the system took the drag away): it
    /// goes to the back, or springs back into place.
    private func finishSwipe(_ end: HorizontalPanGesture.End) {
        let outcome = CardSwipeOutcome.resolve(end, width: max(cardWidth, 1), distance: 0.25, fling: 0.5)
        guard outcome != .stay else {
            withAkifiMotion(.settle, reduceMotion: reduceMotion) { dragX = 0 }
            return
        }
        HapticManager.selection()
        withAkifiMotion(.commit, reduceMotion: reduceMotion) {
            dragX = 0
            show(outcome == .next ? (front + 1) % total : (front - 1 + total) % total)
        }
    }

    private func bringForward(_ index: Int) {
        guard index != front || isFanned else { return }
        HapticManager.selection()
        withAkifiMotion(.commit, reduceMotion: reduceMotion) {
            show(index)
            isFanned = false
        }
    }

    /// Puts item `index` in front (`count` = the «Новый счёт» card).
    private func show(_ index: Int) {
        if index >= count {
            onAddCard = true
        } else {
            selectedIndex = index
            onAddCard = false
        }
    }

    // MARK: Controls

    /// «Все счета» fans the stack out (and back); «+» adds an account.
    private var controls: some View {
        HStack(spacing: 4) {
            if total > 1 {
                Button {
                    HapticManager.light()
                    withAkifiMotion(.reveal, reduceMotion: reduceMotion) { isFanned.toggle() }
                } label: {
                    Label(
                        String(localized: String.LocalizationValue(isFanned ? "home.deck.collapse" : "home.deck.all")),
                        systemImage: isFanned ? "chevron.up" : "chevron.down"
                    )
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(Text(verbatim: title(of: front)))
                .accessibilityAdjustableAction { direction in
                    // VoiceOver: swipe up / down moves through the accounts,
                    // like the carousel's page dots.
                    withAkifiMotion(.commit, reduceMotion: reduceMotion) {
                        switch direction {
                        case .increment: show((front + 1) % total)
                        case .decrement: show((front - 1 + total) % total)
                        @unknown default: break
                        }
                    }
                }
            }

            Button {
                onAddAccount?()
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "home.addAccount"))
        }
    }
}
