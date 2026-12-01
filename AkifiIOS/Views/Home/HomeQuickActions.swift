import SwiftUI

/// The row of round shortcuts under the account card (1.6.1, Vladimir:
/// «долги постоянно мозолят глаза… общий счёт — какой-то кнопкой»): what
/// used to be three full-width cards — the shared account's overview,
/// «Долги», new Apple Pay payments — as compact pills. «Долги» carries no sums, «Оплаты» the
/// count waiting to be filed.
struct HomeQuickActions: View {
    @Environment(AppViewModel.self) private var appViewModel
    /// The selected account when it is shared: its overview pill.
    let sharedAccount: Account?

    @State private var showPayments = false
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 30

    var body: some View {
        let dataStore = appViewModel.dataStore
        let open = appViewModel.debts.entries(dataStore: dataStore).filter(\.isOpen)
        let payments = PendingPaymentsStore.shared.count

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let sharedAccount {
                    NavigationLink {
                        SharedAccountDetailView(account: sharedAccount)
                    } label: {
                        pill(icon: "person.2.fill", tint: Color(hex: sharedAccount.color),
                             title: String(localized: "home.quick.shared"))
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink {
                    DebtsListView()
                } label: {
                    // No sums on Home (Vladimir, 2026-11-29: «убери цифру») —
                    // they live on the «Долги» screen; only the dot for an
                    // overdue one.
                    pill(icon: "person.line.dotted.person.fill", tint: DebtsSummaryCard.tint,
                         title: String(localized: "debts.title"),
                         alert: open.contains(where: \.isOverdue))
                }
                .buttonStyle(.plain)
                .spotlight(.debtsCard)

                if payments > 0 {
                    Button {
                        showPayments = true
                    } label: {
                        pill(icon: "wave.3.right", tint: .indigo,
                             title: String(localized: "home.quick.payments"),
                             values: [PillValue(text: "\(payments)", color: .secondary)])
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 1)
        }
        .scrollClipDisabled()
        .sheet(isPresented: $showPayments) {
            NavigationStack { PendingPaymentsView(showsClose: true) }
        }
        // Re-asks the server when a debt appears or disappears.
        .task(id: dataStore.debtAccounts.map(\.id)) {
            await appViewModel.debts.refresh(dataStore: dataStore, maxAge: 120)
        }
    }

    struct PillValue: Equatable {
        let text: String
        let color: Color
    }

    private func pill(icon: String, tint: Color, title: String, values: [PillValue] = [], alert: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: iconSize, height: iconSize)
                .background(tint.opacity(0.15), in: Circle())
                .overlay(alignment: .topTrailing) {
                    if alert {
                        Circle().fill(Color.warning).frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
                    }
                }
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            ForEach(values, id: \.text) { value in
                Text(verbatim: value.text)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(value.color)
            }
        }
        .lineLimit(1)
        .padding(.leading, 7)
        .padding(.trailing, 14)
        .padding(.vertical, 7)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
        .contentShape(Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// «Ноябрь»: the month's income and expense as one card — a bar split in
/// their proportion, the two sums under it, the result on the right
/// (Settings → «Итоги»). Replaces the two plain tiles.
struct MonthFlowCard: View {
    let title: String
    let incomeText: String
    let expenseText: String
    /// nil hides the result.
    let netText: String?
    let netIsNegative: Bool
    /// Income's part of income + expense, 0…1; nil when both are zero.
    let incomeShare: Double?
    /// What the card is about (the selected account): when it changes the
    /// bar fills anew, left to right.
    var scope: String = ""

    /// 0…1: how much of the bar is revealed.
    @State private var fill: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Accessibility sizes: income over expense, each the card's full width
    /// (side by side at AX3 the labels broke mid-word — «До-ходы» — and the
    /// sums were cut).
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func playFill() {
        guard !reduceMotion else { fill = 1; return }
        fill = 0
        withAnimation(AkifiMotion.reveal.animation(reduceMotion: reduceMotion).delay(0.08)) { fill = 1 }
    }

    /// Income's share of the month's turnover; nil for an empty month.
    static func share(income: Int64, expense: Int64) -> Double? {
        let total = max(income, 0) + max(expense, 0)
        guard total > 0 else { return nil }
        return Double(max(income, 0)) / Double(total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                if let netText {
                    Text(verbatim: netText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AmountTone.color(for: netText, meaning: netIsNegative ? Color.expense : Color.income))
                        .contentTransition(.numericText())
                }
            }

            GeometryReader { geo in
                let gap: CGFloat = incomeShare == nil || incomeShare == 0 || incomeShare == 1 ? 0 : 3
                let incomeWidth = (geo.size.width - gap) * (incomeShare ?? 0)
                HStack(spacing: gap) {
                    if let incomeShare {
                        if incomeShare > 0 {
                            Capsule().fill(Color.income).frame(width: max(incomeWidth, 8))
                        }
                        if incomeShare < 1 {
                            Capsule().fill(Color.expense)
                        }
                    } else {
                        Capsule().fill(Color(.tertiarySystemFill))
                    }
                }
                .akifiAnimation(.settle, value: incomeShare)
                // The colours sweep in over a grey track.
                .mask(alignment: .leading) {
                    Capsule().frame(width: max(geo.size.width * fill, 0))
                }
                .background(Color(.tertiarySystemFill), in: Capsule())
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            .onAppear { playFill() }
            .onChange(of: scope) { playFill() }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    column(String(localized: "common.incomes"), incomeText, icon: "arrow.up.right", color: .income, alignment: .leading)
                    column(String(localized: "common.expenses"), expenseText, icon: "arrow.down.left", color: .expense, alignment: .leading)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    column(String(localized: "common.incomes"), incomeText, icon: "arrow.up.right", color: .income, alignment: .leading)
                    Spacer(minLength: 8)
                    column(String(localized: "common.expenses"), expenseText, icon: "arrow.down.left", color: .expense, alignment: .trailing)
                }
            }
        }
        .akifiCard()
        // The sums roll to the new account's numbers.
        .akifiAnimation(.settle, value: incomeText)
        .akifiAnimation(.settle, value: expenseText)
        .akifiAnimation(.settle, value: netText)
        .accessibilityElement(children: .combine)
    }

    private func column(_ label: String, _ amount: String, icon: String, color: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Label(label, systemImage: icon)
                .labelStyle(.titleAndIcon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: amount)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                // «0 ₽» is neither income nor expense: neutral.
                .foregroundStyle(AmountTone.color(for: amount, meaning: color))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
        }
    }
}

/// The selected account, pinned under Home's title once its card has
/// scrolled away: icon, name, balance, this month's income and expense.
/// A tap goes back to the top.
/// Whether Home has scrolled past its account card.
@Observable @MainActor
final class HomePinnedAccountState {
    var isPinned = false
}

/// `HomePinnedAccountBar` while the card is out of sight. Reads the
/// pinned state itself, so only this overlay runs again when it flips.
struct HomePinnedAccountOverlay: View {
    let state: HomePinnedAccountState
    let account: Account?

    var body: some View {
        if state.isPinned, let account {
            HomePinnedAccountBar(account: account) {
                HapticManager.light()
                HomeScrollToTop.run()
            }
            .padding(.horizontal)
            .padding(.top, 6)
            // Slides down from the bar; fades with Reduce Motion.
            .akifiTransition(from: .top)
        }
    }
}

struct HomePinnedAccountBar: View {
    @Environment(AppViewModel.self) private var appViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let account: Account
    var onTap: () -> Void

    /// How far Home scrolls before the account card is out of sight.
    static let threshold: CGFloat = 250

    static func isPinned(offset: CGFloat) -> Bool { offset > threshold }

    var body: some View {
        let store = appViewModel.dataStore
        let cm = appViewModel.currencyManager
        let hidden = HiddenBalances.ids().contains(account.id)
        let flow = store.currentMonthFlow(for: account)
        Button(action: onTap) {
            HStack(spacing: 10) {
                Text(account.icon)
                    .font(.body)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    // The month's sums need room the capped bar doesn't
                    // have at accessibility sizes (they read «+150 0…»).
                    if !hidden, !dynamicTypeSize.isAccessibilitySize {
                        let income = CurrencyManager.signed(cm.formatTotal(flow.income.displayAmount), prefix: "+")
                        let expense = CurrencyManager.signed(cm.formatTotal(flow.expense.displayAmount), prefix: "-")
                        HStack(spacing: 8) {
                            Text(verbatim: income)
                                .foregroundStyle(AmountTone.color(for: income, meaning: Color.income))
                            Text(verbatim: expense)
                                .foregroundStyle(AmountTone.color(for: expense, meaning: Color.expense))
                        }
                        .font(.caption)
                        .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                Text(verbatim: hidden ? "•••" : cm.formatBalance(store.balance(for: account).displayAmount))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
            }
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .akifiGlass(in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // Chrome under the title, like the bars: it stops growing at the
        // largest standard size (at AX3 it read «Cha… 14…»).
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityHint(String(localized: "home.pinned.hint"))
    }
}

/// Scrolls Home to its very top with the large title open. SwiftUI's
/// `scrollTo(edge: .top)` / `scrollTo(y:)` stop where the content starts —
/// the title stays small and the page looks cut (the «мигание», twice,
/// 2026-11-29) — so this asks the scroll view itself for the offset the
/// system rests at: its top inset plus the room the large title opens into.
@MainActor
enum HomeScrollToTop {
    /// How much taller the navigation bar is with its large title open.
    static let largeTitleExtra: CGFloat = 52

    /// The resting offset at the top: `inset` is the scroll view's adjusted
    /// top inset now, `barHeight` the navigation bar's current height.
    static func targetOffset(inset: CGFloat, barHeight: CGFloat, largeTitles: Bool) -> CGFloat {
        let collapsed = barHeight < 60
        return -(inset + (largeTitles && collapsed ? largeTitleExtra : 0))
    }

    static func run() {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return }
        var best: UIScrollView?
        func collect(_ view: UIView) {
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled, scroll.window != nil,
               scroll.contentSize.height > scroll.bounds.height, scroll.bounds.height > 300,
               scroll.bounds.height * scroll.bounds.width > (best.map { $0.bounds.height * $0.bounds.width } ?? 0) {
                best = scroll
            }
            view.subviews.forEach(collect)
        }
        collect(window)
        guard let scroll = best else { return }
        var bar: UINavigationBar?
        var responder: UIResponder? = scroll
        while let next = responder?.next {
            if let controller = next as? UIViewController, let nav = controller.navigationController {
                bar = nav.navigationBar
                break
            }
            responder = next
        }
        let y = targetOffset(
            inset: scroll.adjustedContentInset.top,
            barHeight: bar?.frame.height ?? 44,
            largeTitles: bar?.prefersLargeTitles ?? true
        )
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: true)
    }
}
