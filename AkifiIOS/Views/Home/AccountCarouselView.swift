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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hiddenBalances: Set<String> = HiddenBalancesStore.get()
    @State private var dragOffset: CGFloat = 0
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
                // with the active card.
                if pageCount > 1 {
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
            .gesture(
                pageCount > 1
                ? DragGesture(minimumDistance: 15)
                    .onChanged { value in
                        guard !isAnimating else { return }
                        dragOffset = value.translation.width
                    }
                    .onEnded { value in
                        guard !isAnimating else { return }
                        let threshold = cardWidth * 0.2
                        let goNext = value.translation.width < -threshold || value.predictedEndTranslation.width < -cardWidth * 0.4
                        let goPrev = value.translation.width > threshold || value.predictedEndTranslation.width > cardWidth * 0.4

                        if goNext || goPrev {
                            isAnimating = true
                            // The tick lands as the card commits, not when
                            // the slide ends.
                            HapticManager.selection()
                            let newPage = goNext ? nextPage : prevPage
                            let target: CGFloat = goNext ? -pageStride : pageStride
                            withAnimation(AccountCarouselMotion.commit(reduceMotion: reduceMotion)) {
                                dragOffset = target
                            } completion: {
                                // Update both atomically, with no animation:
                                // the slots swap accounts here, and a card's
                                // cover ⇄ tint animation would otherwise play
                                // across the swap — the flicker when leaving
                                // an account with a photo (device, 2026-11-28).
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
                        } else {
                            withAnimation(AccountCarouselMotion.settle(reduceMotion: reduceMotion)) {
                                dragOffset = 0
                            }
                        }
                    }
                : nil
            )

            pageControl
        }
        .homeAccountsUpkeep(accounts)
        // An account chosen elsewhere (primary, a new one) leaves the
        // «Новый счёт» card.
        .onChange(of: selectedIndex) { _, _ in onAddPage = false }
        .onChange(of: accounts.count) { _, _ in onAddPage = false }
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
                            .animation(.easeInOut(duration: 0.2), value: selectedIndex)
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
            onSetPrimary: onSetPrimary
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

    static func commit(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.82)
    }

    static func settle(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.3, dampingFraction: 0.75)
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
    let account: Account
    let balance: Int64
    @Binding var hiddenBalances: Set<String>
    var onEditAccount: ((Account) -> Void)?
    var onShareAccount: ((Account) -> Void)?
    var onSetPrimary: ((Account) -> Void)?
    /// Behind the front card of the deck: only the top strip shows.
    var peeking = false

    var body: some View {
        AccountCardView(
            account: account,
            balance: balance,
            isBalanceHidden: hiddenBalances.contains(account.id),
            onToggleHidden: {
                HapticManager.light()
                hiddenBalances = HiddenBalancesStore.toggle(account.id)
            },
            onTogglePrimary: { onSetPrimary?(account) },
            onShare: { onShareAccount?(account) },
            onEdit: { onEditAccount?(account) },
            peeking: peeking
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
    /// Behind the deck's front card (`AccountDeckView`): the content gives
    /// way to one line — icon, name, balance — that fits the visible strip.
    /// The same view throughout, so a card coming forward keeps its colour
    /// and the content fades in as it lands.
    var peeking = false

    @ScaledMetric(relativeTo: .title3) private var iconTileSize: CGFloat = 40
    /// Floor for the content when the card is narrow; the card's height
    /// itself comes from `BankCardProportionLayout`.
    @ScaledMetric(relativeTo: .body) private var contentMinHeight: CGFloat = 158

    private var accountColor: Color { Color(hex: account.color) }
    private var fmt: CurrencyManager { appViewModel.currencyManager }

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

            // Balance at the bottom edge, like a card in Wallet.
            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 2) {
                balanceRow
                monthFlowRow
            }
        }
        .frame(minHeight: contentMinHeight, alignment: .topLeading)
        .opacity(peeking ? 0 : 1)
        .overlay(alignment: .topLeading) {
            if peeking { peekStrip }
        }

        // A bank card's proportions (Wallet): at least width ÷ 1.586 tall,
        // taller only when Dynamic Type needs it.
        BankCardProportionLayout(aspect: AccountCoverCrop.cardAspect) {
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
        .animation(.easeInOut(duration: 0.25), value: cover != nil)
        .task(id: account.coverPath) {
            await appViewModel.accountCovers.load(account.coverPath)
        }
    }

    // MARK: - Subviews

    /// The one line a card behind the deck's front card shows.
    private var peekStrip: some View {
        HStack(spacing: 8) {
            Text(account.icon)
                .font(.subheadline)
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

    private var header: some View {
        HStack(spacing: 12) {
            Text(account.icon)
                .font(.title3)
                .frame(width: iconTileSize, height: iconTileSize)
                .background(palette.iconTileFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(account.name)
                        .font(.headline)
                        .foregroundStyle(palette.primary)
                        .lineLimit(1)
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

            Spacer(minLength: 0)

            actionsMenu
        }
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

    private var balanceRow: some View {
        HStack(spacing: 4) {
            Text(verbatim: fmt.formatBalance(balance.displayAmount))
                .font(.largeTitle.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(fmt.showsNegative(balance.displayAmount) ? palette.expense : palette.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .blur(radius: isBalanceHidden ? 10 : 0)
                // A hidden balance stays hidden from VoiceOver too.
                .accessibilityHidden(isBalanceHidden)

            Button {
                onToggleHidden?()
            } label: {
                Image(systemName: isBalanceHidden ? "eye.slash" : "eye")
                    .font(.body)
                    .foregroundStyle(palette.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isBalanceHidden ? String(localized: "account.showBalance") : String(localized: "account.hideBalance"))

            Spacer(minLength: 0)
        }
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
        .foregroundStyle(color)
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

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width ?? child.sizeThatFits(.unspecified).width
        let natural = child.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGSize(width: width, height: max(natural, Self.proportionalHeight(width: width, aspect: aspect, cap: maxProportionalHeight)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }

    static func proportionalHeight(width: CGFloat, aspect: CGFloat, cap: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0, aspect > 0 else { return 0 }
        return min(width / aspect, cap)
    }
}
