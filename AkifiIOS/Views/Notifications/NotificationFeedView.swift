import SwiftUI

/// The feed's rows from the app's state: live ones and the history.
@MainActor
struct NotificationFeedContent {
    let action: [NotificationFeedItem]
    let history: [NotificationFeedItem]

    init(app: AppViewModel, now: Date = Date()) {
        let cm = app.currencyManager
        let money = SubscriptionMoney(currencyManager: cm)
        action = NotificationFeed.actionItems(
            paymentDates: PendingPaymentsStore.shared.items.map(\.date),
            subscriptions: app.dataStore.subscriptions,
            debts: app.debts.entries(dataStore: app.dataStore),
            amountText: { money.amount($0, currency: $1) },
            now: now
        )
        history = NotificationFeed.historyItems(NotificationFeedStore.shared.rows, now: now)
    }

    var isEmpty: Bool { action.isEmpty && history.isEmpty }
    var actionIds: Set<String> { Set(action.map(\.id)) }
}

/// «Уведомления» (2026-12-01): what needs a tap now — payments to file,
/// charges and debts due — and the pushes of the last 30 days by day.
/// Opened by the bell on Home.
struct NotificationFeedView: View {
    @Environment(AppViewModel.self) private var app
    @Environment(\.shell) private var shell
    @Environment(\.dismiss) private var dismiss

    /// What was seen before this visit: the rows newer than it get a dot.
    @State private var seenAtOpen: NotificationFeedSeen?
    @State private var showPayments = false
    @State private var destination: Destination?

    private var store: NotificationFeedStore { .shared }

    private enum Destination: Hashable, Identifiable {
        case subscription(String)
        case debt(String)
        var id: Self { self }
    }

    var body: some View {
        let content = NotificationFeedContent(app: app)
        let seen = seenAtOpen ?? store.seen
        List {
            if !content.action.isEmpty {
                Section(String(localized: "notifications.section.attention")) {
                    ForEach(content.action) { item in
                        row(item, isNew: NotificationFeed.isNew(item, seen: seen), showsTime: false)
                    }
                }
            }
            ForEach(NotificationFeed.days(content.history), id: \.day) { day in
                Section(dayTitle(day.day)) {
                    ForEach(day.items) { item in
                        row(item, isNew: NotificationFeed.isNew(item, seen: seen), showsTime: true)
                    }
                }
            }
            if store.loadFailed {
                Section {
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        Label(String(localized: "notifications.loadFailed"), systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if content.isEmpty {
                if store.hasLoaded {
                    EmptyStateView(
                        title: String(localized: "notifications.empty.title"),
                        systemImage: "bell",
                        description: String(localized: "notifications.empty.body")
                    )
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle(String(localized: "notifications.title"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.refresh() }
        .task {
            if seenAtOpen == nil { seenAtOpen = store.seen }
            AnalyticsService.logScreen("Notifications")
            store.markSeen(actionIds: content.actionIds)
            await store.refresh()
        }
        .onDisappear {
            store.markSeen(actionIds: NotificationFeedContent(app: app).actionIds)
        }
        .sheet(isPresented: $showPayments) {
            NavigationStack { PendingPaymentsView(showsClose: true) }
        }
        .navigationDestination(item: $destination) { destination in
            switch destination {
            case .subscription(let id):
                if let sub = app.dataStore.subscriptions.first(where: { $0.id == id }) {
                    SubscriptionDetailView(subscriptionId: id, initial: sub)
                }
            case .debt(let id):
                DebtDetailView(accountId: id)
            }
        }
    }

    private func row(_ item: NotificationFeedItem, isNew: Bool, showsTime: Bool) -> some View {
        Button {
            open(item.route)
        } label: {
            NotificationFeedRow(item: item, isNew: isNew, showsTime: showsTime)
        }
        .buttonStyle(.plain)
        .disabled(item.route == nil)
    }

    private func open(_ route: NotificationFeedItem.Route?) {
        guard let route else { return }
        HapticManager.light()
        switch route {
        case .payments:
            showPayments = true
        case .subscription(let id):
            destination = .subscription(id)
        case .debt(let id):
            destination = .debt(id)
        case .tab(let tab):
            dismiss()
            shell.selectTab(tab)
        case .screen(let screen):
            shell.openScreen(screen)
        case .quickEntry:
            shell.quickEntry()
        }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = AppDateFormatters.localCalendar
        if calendar.isDateInToday(day) { return String(localized: "date.today") }
        if calendar.isDateInYesterday(day) { return String(localized: "date.yesterday") }
        return AppDateFormatters.dayMonthLong.string(from: day)
    }
}

/// One row: the icon of its kind, title, text, time and a dot when new.
struct NotificationFeedRow: View {
    let item: NotificationFeedItem
    let isNew: Bool
    let showsTime: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: Self.symbol(item.kind))
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(Circle().fill(tint.opacity(0.15)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if showsTime {
                        Text(AppDateFormatters.shortTime.string(from: item.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    if isNew {
                        Circle()
                            .fill(Color.accent)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                }
                if let body = item.body {
                    Text(body)
                        .font(.subheadline)
                        .foregroundStyle(item.isUrgent ? Color.red : .secondary)
                        .lineLimit(3)
                }
            }
            if item.route != nil {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isNew ? String(localized: "notifications.unread") : "")
        .accessibilityAddTraits(item.route == nil ? [] : .isButton)
    }

    private var tint: Color {
        if item.isUrgent { return .red }
        return switch item.kind {
        case .payments: .indigo
        case .subscription: .purple
        case .debt: DebtsSummaryCard.tint
        case .largeExpense: .orange
        case .budget: .orange
        case .weeklyPace: .blue
        case .inactivity: .teal
        case .savings: .green
        case .weeklyDigest: .indigo
        case .other: .gray
        }
    }

    static func symbol(_ kind: NotificationFeedItem.Kind) -> String {
        switch kind {
        case .payments: "wave.3.right"
        case .subscription: "repeat"
        case .debt: "person.line.dotted.person.fill"
        case .largeExpense: "banknote.fill"
        case .budget: "chart.pie.fill"
        case .weeklyPace: "speedometer"
        case .inactivity: "square.and.pencil"
        case .savings: "target"
        case .weeklyDigest: "book.pages.fill"
        case .other: "bell.fill"
        }
    }
}
