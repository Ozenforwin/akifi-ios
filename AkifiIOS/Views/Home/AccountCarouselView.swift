import SwiftUI

// MARK: - Hidden Balances Storage

enum HiddenBalancesStore {
    private static let key = "akifi-hidden-balances"

    static func get() -> Set<String> {
        guard let array = UserDefaults.standard.stringArray(forKey: key) else { return [] }
        return Set(array)
    }

    static func set(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: key)
    }

    static func toggle(_ accountId: String) -> Set<String> {
        var ids = get()
        if ids.contains(accountId) {
            ids.remove(accountId)
        } else {
            ids.insert(accountId)
        }
        set(ids)
        return ids
    }
}

// MARK: - AccountCarouselView

/// Home's hero: one account card at a time, swiped left / right (wrapping
/// around). The card is content, not glass, washed in the account's own
/// colour (`.akifiCard(tint:)` — Vladimir: the white cards lost which
/// account is which, 2026-11-28); the colour also marks the icon tile, the
/// primary star and the selected page dot. An account whose owner set a
/// cover photo shows it instead of the wash (`AccountCoverViews.swift`).
struct AccountCarouselView: View {
    @Environment(AppViewModel.self) private var appViewModel
    let accounts: [Account]
    @Binding var selectedIndex: Int
    let balanceFor: (Account) -> Int64
    var onAddAccount: (() -> Void)?
    var onEditAccount: ((Account) -> Void)?
    var onShareAccount: ((Account) -> Void)?
    var onSetPrimary: ((Account) -> Void)?
    /// «Изменить порядок» in the card's menu; nil hides it.
    var onReorder: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hiddenBalances: Set<String> = HiddenBalancesStore.get()
    @State private var dragOffset: CGFloat = 0
    /// A swipe's touch-up must not press the eye under the finger.
    @State private var tapGuard = CardSwipeTapGuard()
    @State private var isAnimating = false
    /// The carousel's width — one card. Measured (instead of a
    /// `GeometryReader` with a fixed height), so the card's height follows
    /// its content and grows with Dynamic Type.
    @State private var cardWidth: CGFloat = 0
    /// The glass «Новый счёт» card after the last account is showing
    /// (`selectedIndex` keeps the last account meanwhile).
    @State private var onAddPage = AddAccountCard.harnessStartsHere

    /// Gap between neighbouring cards while they are dragged.
    static let cardSpacing: CGFloat = 12

    /// The accounts, then the «Новый счёт» card (when adding is possible).
    private var pageCount: Int { accounts.count + (onAddAccount == nil ? 0 : 1) }
    private var currentPage: Int { onAddPage ? accounts.count : selectedIndex }
    private var nextPage: Int { (currentPage + 1) % pageCount }
    private var prevPage: Int { (currentPage - 1 + pageCount) % pageCount }
    private var nextIndex: Int { (selectedIndex + 1) % accounts.count }
    private var prevIndex: Int { (selectedIndex - 1 + accounts.count) % accounts.count }

    /// Distance between the leading edges of neighbouring cards.
    private var pageStride: CGFloat { cardWidth + Self.cardSpacing }

    /// How far the drag has gone, in cards (−1 … 1 while dragging).
    private var progress: CGFloat { pageStride > 0 ? dragOffset / pageStride : 0 }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .top) {
                // Neighbours one stride to either side, dragged together
                // with the active card. Not before the width is known: they
                // would lie on top of it while the carousel fades in (back
                // from moving the accounts).
                if pageCount > 1 && cardWidth > 0 {
                    pageView(nextPage)
                        .carouselMotion(position: progress + 1, reduceMotion: reduceMotion)
                        .offset(x: dragOffset + pageStride)
                        .accessibilityHidden(true)
                    pageView(prevPage)
                        .carouselMotion(position: progress - 1, reduceMotion: reduceMotion)
                        .offset(x: dragOffset - pageStride)
                        .accessibilityHidden(true)
                }

                pageView(currentPage)
                    .carouselMotion(position: progress, reduceMotion: reduceMotion)
                    .offset(x: dragOffset)
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
            .clipped()
            .contentShape(Rectangle())
            // A UIKit pan that starts only on a sideways movement: a vertical
            // scroll that begins on the card never moves it, and a drag the
            // system cancels springs back (UX audit, 2026-11-29).
            .gesture(HorizontalPanGesture(isEnabled: pageCount > 1) { dx in
                tapGuard.dragChanged()
                guard !isAnimating else { return }
                dragOffset = dx
            } onEnded: { end in
                tapGuard.dragEnded()
                guard !isAnimating else { return }
                finishDrag(end)
            })

            pageControl
        }
        .homeAccountsUpkeep(accounts)
        // An account chosen elsewhere (primary, a new one) leaves the
        // «Новый счёт» card.
        .onChange(of: selectedIndex) { _, _ in onAddPage = false }
        .onChange(of: accounts.count) { _, _ in onAddPage = false }
    }

    /// The finger left the card (or the system took the drag away): slide
    /// on to the neighbour, or spring back.
    private func finishDrag(_ end: HorizontalPanGesture.End) {
        let outcome = CardSwipeOutcome.resolve(
            end, width: cardWidth,
            distance: AccountCarouselMotion.commitDistance, fling: AccountCarouselMotion.commitFling
        )
        guard outcome != .stay else {
            withAkifiMotion(.settle, reduceMotion: reduceMotion) { dragOffset = 0 }
            return
        }
        isAnimating = true
        // The tick lands as the card commits, not when the slide ends.
        HapticManager.selection()
        let goNext = outcome == .next
        let newPage = goNext ? nextPage : prevPage
        let target: CGFloat = goNext ? -pageStride : pageStride
        withAnimation(AkifiMotion.commit.animation(reduceMotion: reduceMotion)) {
            dragOffset = target
        } completion: {
            // Update both atomically, with no animation: the slots swap
            // accounts here, and a card's cover ⇄ tint animation would
            // otherwise play across the swap — the flicker when leaving an
            // account with a photo (device, 2026-11-28).
            var swap = SwiftUI.Transaction()
            swap.disablesAnimations = true
            withTransaction(swap) {
                if newPage == accounts.count {
                    onAddPage = true
                } else {
                    onAddPage = false
                    selectedIndex = newPage
                }
                dragOffset = 0
            }
            isAnimating = false
        }
    }

    // MARK: - Page control

    /// Page dots (the selected one in the account's colour) and the
    /// add-account button. For VoiceOver the dots are one adjustable
    /// element — swipe up / down switches the account, which the custom
    /// drag doesn't offer.
    private var pageControl: some View {
        HStack(spacing: 4) {
            if accounts.count > 1 {
                HStack(spacing: 6) {
                    ForEach(0..<accounts.count, id: \.self) { index in
                        Capsule()
                            .fill(index == currentPage ? Color(hex: accounts[index].color) : Color(.tertiaryLabel))
                            .frame(width: index == currentPage ? 20 : 6, height: 6)
                            .akifiAnimation(.settle, value: selectedIndex)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(String(localized: "common.account"))
                .accessibilityValue(Text(verbatim: accounts.indices.contains(selectedIndex) ? accounts[selectedIndex].name : ""))
                .accessibilityAdjustableAction { direction in
                    guard !isAnimating else { return }
                    switch direction {
                    case .increment: onAddPage = false; selectedIndex = nextIndex
                    case .decrement: onAddPage = false; selectedIndex = prevIndex
                    @unknown default: break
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

    /// An account's card, or the «Новый счёт» card after the last one.
    @ViewBuilder
    private func pageView(_ page: Int) -> some View {
        if page < accounts.count {
            cardView(for: page)
        } else {
            // The glow runs only while this card is the one on screen or
            // being dragged in. As the hidden neighbour of the first / last
            // account it kept redrawing a blurred gradient every frame —
            // Home scrolled at ~20 fps on «Семейный» (device, 2026-11-29).
            AddAccountCard(onAdd: { onAddAccount?() }, glows: page == currentPage || dragOffset != 0)
        }
    }

    private func cardView(for index: Int) -> some View {
        let account = accounts[index]
        return HomeAccountCard(
            account: account,
            balance: balanceFor(account),
            hiddenBalances: $hiddenBalances,
            onEditAccount: onEditAccount,
            onShareAccount: onShareAccount,
            onSetPrimary: onSetPrimary,
            onReorder: onReorder,
            tapGuard: tapGuard
        )
        // One view per ACCOUNT, not per slot: after a swipe the slot shows
        // another account as a fresh card (its cover already in memory),
        // instead of the old card animating into the new one.
        .id(account.id)
    }
}

// MARK: - Carousel motion

/// How a carousel card moves with the drag (1.6.1, Vladimir: «крутые
/// анимации переключения между счетами»): the leaving card shrinks a
/// little and turns away like a page, the arriving one turns in to face
/// the user; the swipe lands on a spring. Reduce Motion keeps the plain
/// slide. Pure, unit-tested.
enum AccountCarouselMotion {
    /// Scale at one card away.
    static let farScale: CGFloat = 0.9
    /// Turn (°) at one card away.
    static let farAngle: Double = 18
    static let farOpacity: Double = 0.55

    /// `position`: 0 = in place, ±1 = one card to the right / left.
    static func transform(position: CGFloat, reduceMotion: Bool) -> (scale: CGFloat, angle: Double, opacity: Double) {
        guard !reduceMotion, position.isFinite else { return (1, 0, 1) }
        let clamped = min(max(position, -1), 1)
        let distance = abs(clamped)
        return (
            1 - (1 - farScale) * distance,
            -Double(clamped) * farAngle,
            1 - (1 - farOpacity) * Double(distance)
        )
    }

    /// A drag past this share of the card's width goes on to the neighbour…
    static let commitDistance: CGFloat = 0.2
    /// …and so does a flick heading past this share.
    static let commitFling: CGFloat = 0.4
}

/// Where a sideways drag on Home's cards ends up — pure, unit-tested.
/// Shared by the carousel and the deck (each with its own thresholds).
enum CardSwipeOutcome: Equatable {
    case next
    case previous
    case stay

    /// `distance`: share of `width` the finger must travel; `fling`: share
    /// the predicted end must pass. A drag the system cancelled stays.
    static func resolve(_ end: HorizontalPanGesture.End, width: CGFloat, distance: CGFloat, fling: CGFloat) -> CardSwipeOutcome {
        guard !end.cancelled, width > 0, end.translation.isFinite, end.velocity.isFinite else { return .stay }
        let predicted = end.predictedTranslation
        if end.translation < -width * distance || predicted < -width * fling { return .next }
        if end.translation > width * distance || predicted > width * fling { return .previous }
        return .stay
    }
}

extension View {
    func carouselMotion(position: CGFloat, reduceMotion: Bool) -> some View {
        let t = AccountCarouselMotion.transform(position: position, reduceMotion: reduceMotion)
        return self
            .scaleEffect(t.scale)
            .rotation3DEffect(
                .degrees(t.angle),
                axis: (x: 0, y: 1, z: 0),
                anchor: position > 0 ? .leading : .trailing,
                perspective: 0.5
            )
            .opacity(t.opacity)
    }
}

// MARK: - Shared by the carousel and the deck

/// An account card on Home with its actions wired.
struct HomeAccountCard: View {
    @Environment(AppViewModel.self) private var appViewModel
    let account: Account
    let balance: Int64
    @Binding var hiddenBalances: Set<String>
    var onEditAccount: ((Account) -> Void)?
    var onShareAccount: ((Account) -> Void)?
    var onSetPrimary: ((Account) -> Void)?
    var onReorder: (() -> Void)?
    /// Behind the front card of the deck: only the top strip shows.
    var peeking = false
    /// The carousel's / deck's swipes: the end of one is not a tap.
    var tapGuard: CardSwipeTapGuard?

    private var tapAllowed: Bool { tapGuard?.allowsTap() ?? true }

    var body: some View {
        AccountCardView(
            account: account,
            balance: balance,
            isBalanceHidden: hiddenBalances.contains(account.id),
            onToggleHidden: {
                guard tapAllowed else { return }
                HapticManager.light()
                hiddenBalances = HiddenBalancesStore.toggle(account.id)
            },
            onTogglePrimary: { if tapAllowed { onSetPrimary?(account) } },
            onShare: { if tapAllowed { onShareAccount?(account) } },
            onEdit: { if tapAllowed { onEditAccount?(account) } },
            onReorder: onReorder.map { reorder in { if tapAllowed { reorder() } } },
            peeking: peeking,
            availableToday: peeking ? nil : availableToday
        )
    }

    /// «Доступно сегодня» for this account — Analytics' number, scoped to
    /// the budgets that cover the account (`AccountAvailableToday`); nil
    /// without one.
    private var availableToday: Decimal? {
        let store = appViewModel.dataStore
        guard !store.budgets.isEmpty else { return nil }
        let resolved = BudgetMetricsStore.shared.resolved(for: store)
        return AccountAvailableToday.amount(
            accountId: account.id,
            budgets: store.budgets,
            metrics: resolved.mapValues(\.metrics),
            currencyContext: store.currencyContext
        )
    }
}

/// Upkeep of Home's account cards, whichever way they are shown.
struct HomeAccountsUpkeep: ViewModifier {
    @Environment(AppViewModel.self) private var appViewModel
    let accounts: [Account]

    func body(content: Content) -> some View {
        content
            // Membership drives the "shared" badge (B7). Re-checked when the
            // account list changes (new account, accepted invite); the store
            // throttles to one round-trip per minute.
            .task(id: accounts.map(\.id)) {
                await appViewModel.dataStore.accountMembership.refresh(viewerId: appViewModel.dataStore.profile?.id)
            }
            // Cached covers nobody points at any more (replaced, account gone)
            // leave the device. The user's real accounts, not the demo ones.
            .task(id: liveCoverPaths) {
                guard !appViewModel.dataStore.accounts.isEmpty else { return }
                await appViewModel.accountCovers.prune(keeping: liveCoverPaths)
            }
    }

    private var liveCoverPaths: Set<String> {
        Set(appViewModel.dataStore.accounts.compactMap(\.coverPath))
    }
}

extension View {
    func homeAccountsUpkeep(_ accounts: [Account]) -> some View {
        modifier(HomeAccountsUpkeep(accounts: accounts))
    }
}

// MARK: - AccountCardView

/// One account in the carousel: icon tile, name, balance and this month's
/// income / expense. Hiding the balance is one tap next to the amount; the
/// rarer actions (primary, share, settings) live in the «…» menu.
struct AccountCardView: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.colorScheme) private var colorScheme
    let account: Account
    let balance: Int64
    var isBalanceHidden: Bool = false
    var onToggleHidden: (() -> Void)?
    var onTogglePrimary: (() -> Void)?
    var onShare: (() -> Void)?
    var onEdit: (() -> Void)?
    /// «Изменить порядок» — the menu's way into the mode holding the card
    /// opens (VoiceOver, and whoever never tries holding).
    var onReorder: (() -> Void)?
    /// Behind the deck's front card (`AccountDeckView`): the content gives
    /// way to one line — icon, name, balance — that fits the visible strip.
    /// The same view throughout, so a card coming forward keeps its colour
    /// and the content fades in as it lands.
    var peeking = false
    /// «Доступно сегодня» in the base currency (major units) — shown in the
    /// empty middle of a card without a cover (Vladimir, UX audit
    /// 2026-11-29); nil shows nothing (no budget covers the account).
    var availableToday: Decimal?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.redactionReasons) private var redactionReasons

    @ScaledMetric(relativeTo: .title3) private var iconTileSize: CGFloat = 40
    /// Floor for the content when the card is narrow; the card's height
    /// itself comes from `BankCardProportionLayout`.
    @ScaledMetric(relativeTo: .body) private var contentMinHeight: CGFloat = 158

    /// Accessibility text sizes: the card drops the bank-card proportion
    /// and grows with its content — the name wraps, the eye goes under the
    /// balance (at AX3 the name read «C…» and the balance ran into the eye).
    private var isAccessibilitySize: Bool { dynamicTypeSize.isAccessibilitySize }

    /// The icon tile stops growing at accessibility sizes: at AX3 it took a
    /// third of the card's width.
    private var tileSize: CGFloat { isAccessibilitySize ? min(iconTileSize, 56) : iconTileSize }

    private var accountColor: Color { Color(hex: account.color) }
    private var fmt: CurrencyManager { appViewModel.currencyManager }

    /// Whether «Доступно сегодня» shows: a number, no cover (a photo keeps
    /// its card as it is), the balance not hidden with the eye, not a
    /// privacy-redacted rendering, not a strip behind the deck's front card.
    private var showsAvailableToday: Bool {
        availableToday != nil && cover == nil && !isBalanceHidden && !peeking
            && !redactionReasons.contains(.privacy)
    }

    /// The account's cover photo once it is in memory; until then (and
    /// offline with nothing cached) the tinted card.
    private var cover: AccountCoverImage? {
        appViewModel.accountCovers.image(for: account.coverPath)
    }

    private var palette: AccountCardPalette {
        cover == nil ? .forLook(account.cardLook, scheme: colorScheme) : .cover
    }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 12) {
            header

            // Balance at the bottom edge, like a card in Wallet; «Доступно
            // сегодня» in the middle of the space between (accessibility
            // sizes have no spare space — it is just the next line).
            if !isAccessibilitySize { Spacer(minLength: 0) }
            if showsAvailableToday {
                availableTodayLine
                if !isAccessibilitySize { Spacer(minLength: 0) }
            }

            VStack(alignment: .leading, spacing: 2) {
                balanceRow
                monthFlowRow
            }
        }
        .frame(minHeight: isAccessibilitySize ? nil : contentMinHeight, alignment: .topLeading)
        .opacity(peeking ? 0 : 1)
        .overlay(alignment: .topLeading) {
            if peeking { peekStrip }
        }

        // A bank card's proportions (Wallet): at least width ÷ 1.586 tall,
        // taller only when Dynamic Type needs it; at accessibility sizes
        // just as tall as its content.
        BankCardProportionLayout(aspect: AccountCoverCrop.cardAspect, keepsProportion: !isAccessibilitySize) {
            if let cover {
                // A cover replaces the tint: the photo under a scrim, light
                // text, still content — no glass, no shadow (Vladimir, 1.6.0).
                content.accountCoverCard(cover, dim: account.coverDim)
            } else {
                // The account colour at its «Насыщенность», with its texture
                // (the plain tinted card while both are default).
                content.accountColorCard(account.cardLook)
            }
        }
        // Fades the photo in when it finishes loading (one card per account
        // — the carousel never reuses a card for another account).
        .akifiAnimation(.fade, value: cover != nil)
        .task(id: account.coverPath) {
            await appViewModel.accountCovers.load(account.coverPath)
        }
    }

    // MARK: - Subviews

    /// The one line a card behind the deck's front card shows.
    private var peekStrip: some View {
        HStack(spacing: 8) {
            // On a coloured or covered card the outline takes the card's ink.
            EntityIcon(account.icon, hex: palette.usesOwnInk ? nil : account.color, .subheadline)
                .foregroundStyle(palette.primary)
            Text(account.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: isBalanceHidden ? "•••" : fmt.formatBalance(balance.displayAmount))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
        }
        .padding(.top, -6)
        .transition(.opacity)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var header: some View {
        if isAccessibilitySize {
            // Icon and «…» on one row, the name under them on up to two lines.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    iconTile
                    Spacer(minLength: 0)
                    actionsMenu
                }
                nameBlock
            }
        } else {
            HStack(spacing: 12) {
                iconTile
                nameBlock
                Spacer(minLength: 0)
                actionsMenu
            }
        }
    }

    private var iconTile: some View {
        EntityIconTile(account.icon, ink: palette.iconInk(hex: account.color), side: tileSize, radius: 10)
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(account.name)
                    .font(.headline)
                    .foregroundStyle(palette.primary)
                    .lineLimit(isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: isAccessibilitySize)
                if account.isPrimary {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(palette.mark)
                        .accessibilityLabel(String(localized: "account.primary"))
                }
            }

            if isSharedAccount {
                Label(String(localized: "categories.shared"), systemImage: "person.2.fill")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
            }
        }
    }

    /// «Доступно сегодня 1 234 ₽» — secondary text; the amount in the
    /// card's ink, red once nothing is left for today.
    private var availableTodayLine: some View {
        let value = availableToday ?? 0
        let layout = isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return layout {
            Text(String(localized: "home.card.availableToday"))
                .foregroundStyle(palette.secondary)
            Text(verbatim: fmt.formatAmount(value))
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(value > 0 ? palette.primary : palette.expense)
                .privacySensitive()
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    private var actionsMenu: some View {
        Menu {
            Button {
                onTogglePrimary?()
            } label: {
                if account.isPrimary {
                    Label(String(localized: "account.primary"), systemImage: "star.fill")
                } else {
                    Label(String(localized: "account.setPrimary"), systemImage: "star")
                }
            }
            // Already primary: the row only says so (tapping the filled
            // star was a no-op before, too).
            .disabled(account.isPrimary)

            Button {
                onShare?()
            } label: {
                Label(String(localized: "common.share"), systemImage: "square.and.arrow.up")
            }

            if let onReorder {
                Button {
                    onReorder()
                } label: {
                    Label(String(localized: "account.reorder"), systemImage: "arrow.up.arrow.down")
                }
            }

            Divider()

            Button {
                onEdit?()
            } label: {
                Label(String(localized: "account.settings"), systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .frame(width: 32, height: 32)
                .background(palette.controlFill, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(String(localized: "account.actions"))
    }

    @ViewBuilder
    private var balanceRow: some View {
        if isAccessibilitySize {
            // The balance gets the whole width; the eye goes under it.
            VStack(alignment: .leading, spacing: 0) {
                balanceText
                    .frame(maxWidth: .infinity, alignment: .leading)
                eyeButton
                    .padding(.leading, -12)
            }
        } else {
            HStack(spacing: 4) {
                balanceText
                eyeButton
                Spacer(minLength: 0)
            }
        }
    }

    private var balanceText: some View {
        Text(verbatim: fmt.formatBalance(balance.displayAmount))
            .font(.largeTitle.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(fmt.showsNegative(balance.displayAmount) ? palette.expense : palette.primary)
            .lineLimit(1)
            .minimumScaleFactor(isAccessibilitySize ? 0.4 : 0.5)
            .blur(radius: isBalanceHidden ? 10 : 0)
            // A hidden balance stays hidden from VoiceOver too.
            .accessibilityHidden(isBalanceHidden)
    }

    private var eyeButton: some View {
        Button {
            onToggleHidden?()
        } label: {
            Image(systemName: isBalanceHidden ? "eye.slash" : "eye")
                .font(.body)
                .foregroundStyle(palette.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isBalanceHidden ? String(localized: "account.showBalance") : String(localized: "account.hideBalance"))
    }

    /// This month's income and expense on the account — side by side, one
    /// under the other when they don't fit (large Dynamic Type).
    private var monthFlowRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                incomeLabel
                expenseLabel
            }
            VStack(alignment: .leading, spacing: 4) {
                incomeLabel
                expenseLabel
            }
        }
        .font(.subheadline.weight(.semibold))
        .monospacedDigit()
    }

    private var incomeLabel: some View {
        flowLabel(
            text: CurrencyManager.signed(fmt.formatTotal(monthlyIncome.displayAmount), prefix: "+"),
            systemImage: "arrow.up.right",
            color: palette.income,
            accessibilityTitle: String(localized: "summary.monthlyIncome")
        )
    }

    private var expenseLabel: some View {
        flowLabel(
            text: CurrencyManager.signed(fmt.formatTotal(monthlyExpense.displayAmount), prefix: "-"),
            systemImage: "arrow.down.left",
            color: palette.expense,
            accessibilityTitle: String(localized: "summary.monthlyExpense")
        )
    }

    private func flowLabel(text: String, systemImage: String, color: Color, accessibilityTitle: String) -> some View {
        Label {
            Text(verbatim: text)
                .blur(radius: isBalanceHidden ? 6 : 0)
        } icon: {
            Image(systemName: systemImage)
        }
        // Inside a Form (the account form's preview) a Label showed only
        // its icon: «↗ ↙» without the sums.
        .labelStyle(.titleAndIcon)
        // «0 ₽» carries no income / expense meaning: neutral, not green / red.
        .foregroundStyle(AmountTone.color(for: text, meaning: color, neutral: palette.secondary))
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(Text(verbatim: isBalanceHidden ? "" : text))
    }

    // MARK: - Computed (using pre-cached values from DataStore)

    /// B7: membership (`account_members`), not "someone else wrote a row".
    /// The legacy heuristic only bridges the first frames until
    /// membership snapshot has loaded.
    private var isSharedAccount: Bool {
        let dataStore = appViewModel.dataStore
        return AccountSharingIndex.isShared(account, dataStore: dataStore, currentUserId: dataStore.profile?.id)
    }

    /// The pills are "this month", not lifetime totals (they used to show
    /// `accountIncome` / `accountExpense`, which sum the whole history and
    /// count transfer legs as income/expense).
    private var monthFlow: MonthlyAggregate {
        appViewModel.dataStore.currentMonthFlow(for: account)
    }

    private var monthlyIncome: Int64 { monthFlow.income }

    private var monthlyExpense: Int64 { monthFlow.expense }
}

/// One child at the proposed width and at least `width / aspect` tall — the
/// account card in a bank card's proportions (`AccountCoverCrop.cardAspect`),
/// growing past them only when its content needs more (Dynamic Type). The
/// child is placed at the final size, so its background / cover fills it.
struct BankCardProportionLayout: Layout {
    var aspect: CGFloat
    /// Ceiling for the proportional height on very wide containers.
    var maxProportionalHeight: CGFloat = 420
    /// false (accessibility text sizes): exactly as tall as the content.
    var keepsProportion = true

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width ?? child.sizeThatFits(.unspecified).width
        let natural = child.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGSize(width: width, height: Self.height(
            natural: natural, width: width, aspect: aspect, cap: maxProportionalHeight, keepsProportion: keepsProportion
        ))
    }

    /// The card's height: its content's, raised to the bank-card proportion
    /// unless `keepsProportion` is off.
    static func height(natural: CGFloat, width: CGFloat, aspect: CGFloat, cap: CGFloat, keepsProportion: Bool) -> CGFloat {
        guard keepsProportion else { return natural }
        return max(natural, proportionalHeight(width: width, aspect: aspect, cap: cap))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }

    static func proportionalHeight(width: CGFloat, aspect: CGFloat, cap: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0, aspect > 0 else { return 0 }
        return min(width / aspect, cap)
    }
}
