import SwiftUI

// Home's «move the accounts» mode: hold an account card and it is in your
// hand — the cards turn into a list that jiggles like the Home Screen's
// widgets, the same finger drags on. «Готово» or a tap on the rest of Home
// closes it. State in `AccountReorderModel`; rules in
// `.claude/design/liquid-glass.md` §14.

// MARK: - Which card is under the finger

/// The deck shows several accounts at once; it tells the hold gesture
/// around it which one is where. Not observed — read at touch time.
@MainActor
final class AccountCardHitMap {
    /// The deck's slots and the account in each (nil = «Новый счёт»).
    /// Empty for the carousel: the one card is the selected account.
    var slots: [(slot: AccountDeckLayout.Slot, accountId: String?)] = []

    /// The account at `y`, or `selected` when no deck is showing.
    func accountId(atY y: CGFloat, selected: String?) -> String? {
        guard !slots.isEmpty else { return selected }
        guard let index = AccountDeckLayout.topmost(atY: y, slots: slots.map(\.slot)) else { return nil }
        return slots[index].accountId
    }
}

// MARK: - Container

/// The account cards, and the reorder list they turn into. The gesture sits
/// here, outside both: the view that was held goes away while the finger is
/// still down.
struct AccountReorderContainer<Cards: View>: View {
    let model: AccountReorderModel
    let accounts: [Account]
    let selectedId: String?
    let hitMap: AccountCardHitMap
    let balanceFor: (Account) -> Int64
    @ViewBuilder let cards: Cards

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 60
    /// The list's right edge in the window.
    @State private var trailingX: CGFloat?

    /// The grips' column: dragging from here needs no hold.
    private static var gripWidth: CGFloat { 56 }

    /// Rows stop growing where their text does (`AccountReorderList`).
    private var metrics: AccountReorderMetrics { AccountReorderMetrics(rowHeight: min(rowHeight, 100)) }

    var body: some View {
        ZStack(alignment: .top) {
            if model.isEditing {
                AccountReorderList(model: model, accounts: accounts, metrics: metrics, balanceFor: balanceFor)
                    .transition(.opacity)
            } else {
                cards
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .gesture(HoldAndDragGesture(
            isEnabled: accounts.count > 1,
            // In the list a swipe scrolls — with many accounts there is
            // nothing on screen but rows (Vladimir, 2026-12-11).
            holdDuration: model.isEditing ? 0.2 : 0.4,
            gripMinX: model.isEditing ? trailingX.map { $0 - Self.gripWidth } : nil,
            draggable: 0...metrics.height(count: accounts.count),
            onBegan: began, onMoved: moved, onEnded: ended
        ))
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { trailingX = $0 }
        .onChange(of: accounts.map(\.id)) { _, ids in model.sync(with: ids) }
    }

    private func began(_ location: CGPoint) {
        if model.isEditing {
            withAkifiMotion(.settle, reduceMotion: reduceMotion) {
                if model.pickUp(atY: location.y, metrics: metrics) { HapticManager.light() }
            }
        } else {
            HapticManager.medium()
            withAkifiMotion(.reveal, reduceMotion: reduceMotion) {
                model.begin(
                    ids: accounts.map(\.id),
                    holding: hitMap.accountId(atY: location.y, selected: selectedId),
                    fingerY: metrics.clampedCenter(location.y, count: accounts.count)
                )
            }
        }
    }

    private func moved(_ location: CGPoint) {
        guard let newOrder = model.drag(toY: location.y, metrics: metrics) else { return }
        HapticManager.selection()
        withAkifiMotion(.settle, reduceMotion: reduceMotion) { model.arrange(newOrder) }
    }

    private func ended() {
        guard model.held != nil else { return }
        HapticManager.light()
        withAkifiMotion(.settle, reduceMotion: reduceMotion) { model.drop() }
    }
}

// MARK: - List

/// Every account as a row in its own colour, in the order being arranged.
private struct AccountReorderList: View {
    let model: AccountReorderModel
    let accounts: [Account]
    let metrics: AccountReorderMetrics
    let balanceFor: (Account) -> Int64

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .top) {
                // Stable views, moved by offset: the rows never trade places
                // in the hierarchy, so a drag re-creates nothing.
                ForEach(Array(accounts.enumerated()), id: \.element.id) { seed, account in
                    if let index = model.order.firstIndex(of: account.id) {
                        row(account, index: index, seed: seed)
                    }
                }
            }
            .frame(height: metrics.height(count: model.order.count), alignment: .top)
            // The row in hand passes over the hint, not under it.
            .zIndex(1)

            Text(String(localized: "home.reorder.hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 4)
        }
        // A list to arrange, not to read: several rows must fit on screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func row(_ account: Account, index: Int, seed: Int) -> some View {
        let held = model.held?.id == account.id ? model.held : nil
        let top = held.map { $0.centerY - metrics.rowHeight / 2 } ?? metrics.stride * CGFloat(index)
        return AccountReorderRow(account: account, balance: balanceFor(account))
            .frame(height: metrics.rowHeight)
            .accountJiggle(isHeld: held != nil, seed: seed, reduceMotion: reduceMotion)
            // In hand: larger and outlined, the others step back — cards
            // are content and cast no shadow (§3).
            .overlay {
                RoundedRectangle(cornerRadius: AccountReorderRow.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(held != nil ? 0.28 : 0), lineWidth: 1)
            }
            .scaleEffect(held != nil ? 1.04 : 1)
            .opacity(held == nil && model.held != nil ? 0.6 : 1)
            .offset(y: top)
            .zIndex(held != nil ? 1 : 0)
            .accessibilityElement(children: .combine)
            .accessibilitySortPriority(Double(model.order.count - index))
            .accessibilityActions {
                if index > 0 {
                    Button(String(localized: "home.reorder.moveUp")) { move(account.id, by: -1) }
                }
                if index < model.order.count - 1 {
                    Button(String(localized: "home.reorder.moveDown")) { move(account.id, by: 1) }
                }
            }
    }

    private func move(_ id: String, by step: Int) {
        HapticManager.selection()
        withAkifiMotion(.settle, reduceMotion: reduceMotion) { model.move(id, by: step) }
    }
}

/// One account in the list: icon, name, balance, and the grip.
private struct AccountReorderRow: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    let account: Account
    let balance: Int64

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 36

    static let cornerRadius: CGFloat = 18
    private let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    private var cover: AccountCoverImage? { appViewModel.accountCovers.image(for: account.coverPath) }
    private var palette: AccountCardPalette {
        cover == nil ? .forLook(account.cardLook, scheme: colorScheme) : .cover
    }
    private var isBalanceHidden: Bool { HiddenBalancesStore.get().contains(account.id) }

    var body: some View {
        let fmt = appViewModel.currencyManager
        HStack(spacing: 12) {
            EntityIconTile(account.icon, ink: palette.iconInk(hex: account.color), side: tileSize, font: .body, radius: 10)
            HStack(spacing: 4) {
                Text(account.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                if account.isPrimary {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(palette.mark)
                        .accessibilityLabel(String(localized: "account.primary"))
                }
            }
            Spacer(minLength: 8)
            // At accessibility sizes the name needs the whole row.
            if !isBalanceHidden && !dynamicTypeSize.isAccessibilitySize {
                Text(verbatim: fmt.formatBalance(balance.displayAmount))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive()
            }
            Image(systemName: "line.3.horizontal")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .accessibilityHidden(true)
        }
        .accountCoverTextShadow(cover?.tone, dim: account.coverDim, uniform: true)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if let cover {
                AccountCoverBackdrop(cover: cover, uniformScrim: true, dim: account.coverDim)
            } else {
                AccountCardColorFill(look: account.cardLook, shape: shape, showsTexture: contrast != .increased)
            }
        }
        .clipShape(shape)
        .contentShape(shape)
        .task(id: account.coverPath) { await appViewModel.accountCovers.load(account.coverPath) }
    }
}

// MARK: - Jiggle

private extension View {
    /// The Home Screen's «these can be moved» wobble: half a degree for a
    /// full-width row, neighbours out of step.
    @ViewBuilder
    func accountJiggle(isHeld: Bool, seed: Int, reduceMotion: Bool) -> some View {
        if reduceMotion {
            self
        } else {
            let sign: Double = seed.isMultiple(of: 2) ? 1 : -1
            // One picture with a clear margin: a turned photo's own edge is
            // not smoothed and shows as steps.
            padding(2).drawingGroup().padding(-2).phaseAnimator([-1.0, 1.0]) { view, phase in
                view.rotationEffect(.degrees(isHeld ? 0 : phase * sign * 0.45))
            } animation: { _ in
                .easeInOut(duration: seed.isMultiple(of: 3) ? 0.15 : 0.13)
            }
        }
    }
}

// MARK: - The rest of Home

extension View {
    /// Home's other blocks while accounts are being moved: dimmed, and a
    /// tap anywhere on them is «Готово».
    func homeBehindReorder(_ isEditing: Bool, onTap: @escaping () -> Void) -> some View {
        opacity(isEditing ? 0.3 : 1)
            .allowsHitTesting(!isEditing)
            .accessibilityHidden(isEditing)
            .overlay {
                if isEditing {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onTap)
                        .accessibilityHidden(true)
                }
            }
    }
}
