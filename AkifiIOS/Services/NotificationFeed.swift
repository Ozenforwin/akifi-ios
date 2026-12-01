import Foundation

/// A row of «Уведомления» — the bell on Home (2026-12-01).
struct NotificationFeedItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case payments, subscription, debt
        case largeExpense, budget, weeklyPace, inactivity, savings, weeklyDigest, other
    }

    /// Where a tap leads.
    enum Route: Equatable, Sendable {
        case payments
        case subscription(id: String)
        case debt(accountId: String)
        case tab(AppTab)
        case screen(AppScreen)
        case quickEntry
    }

    let id: String
    let kind: Kind
    let title: String
    let body: String?
    let date: Date
    let route: Route?
    /// An overdue debt: drawn in red.
    var isUrgent = false
}

/// A `notification_log` row: what the server sent (smart-notifications,
/// send-weekly-digest). Its owner may read it (RLS `auth.uid() = user_id`).
struct NotificationLogRow: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let notificationType: String
    /// The push as sent: HTML, first line the title (`pushTextFromHtml`).
    let message: String?
    /// weekly_digest: the week's first day.
    let periodStart: String?
    let sentAt: String

    init(id: String, notificationType: String, message: String?, periodStart: String? = nil, sentAt: String) {
        self.id = id
        self.notificationType = notificationType
        self.message = message
        self.periodStart = periodStart
        self.sentAt = sentAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, payload
        case notificationType = "notification_type"
        case sentAt = "sent_at"
    }

    private struct Payload: Decodable {
        let message: String?
        let period_start: String?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        notificationType = try c.decode(String.self, forKey: .notificationType)
        sentAt = try c.decode(String.self, forKey: .sentAt)
        // A payload of another shape never drops the row.
        let payload = try? c.decodeIfPresent(Payload.self, forKey: .payload)
        message = payload?.message
        periodStart = payload?.period_start
    }
}

/// What the user has already seen, per user on this device.
struct NotificationFeedSeen: Codable, Equatable, Sendable {
    /// The feed was last open at this moment: history after it is new.
    var lastSeen: Date?
    /// «Нужно внимание» rows that were on screen then (ids carry the
    /// state, so a new payment or a later due date is new again).
    var actionIds: Set<String> = []
}

/// The feed: live rows that need a tap, then the history of pushes.
enum NotificationFeed {
    /// History shown, days back.
    static let historyDays = 30
    /// Subscriptions charged today or tomorrow.
    static let subscriptionDaysAhead = 1
    /// Debts due within three days, or overdue.
    static let debtDaysAhead = 3

    // MARK: - Нужно внимание

    /// Rows that stay until their cause is gone: Apple Pay payments to
    /// file, subscriptions charged today or tomorrow, debts due soon or
    /// overdue. Payments first, then overdue debts, then by date.
    ///
    /// - amountText: an amount in minor units and its currency, printed.
    static func actionItems(
        paymentDates: [Date],
        subscriptions: [SubscriptionTracker],
        debts: [DebtEntry],
        amountText: (Int64, String?) -> String,
        now: Date = Date(),
        calendar: Calendar = AppDateFormatters.localCalendar
    ) -> [NotificationFeedItem] {
        let today = calendar.startOfDay(for: now)
        var out: [NotificationFeedItem] = []

        if let newest = paymentDates.max() {
            out.append(NotificationFeedItem(
                id: "payments:\(paymentDates.count):\(Int(newest.timeIntervalSince1970))",
                kind: .payments,
                title: String(localized: "payments.title"),
                body: String(localized: "payments.waiting \(paymentDates.count)"),
                date: newest,
                route: .payments
            ))
        }

        var dated: [NotificationFeedItem] = []
        for sub in subscriptions where sub.status == .active {
            guard let charge = SubscriptionOverview.nextCharge(of: sub, today: today, calendar: calendar) else { continue }
            let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: charge)).day ?? -1
            guard (0...subscriptionDaysAhead).contains(days) else { continue }
            let when = days == 0
                ? String(localized: "notifications.subscription.today")
                : String(localized: "notifications.subscription.tomorrow")
            dated.append(NotificationFeedItem(
                id: "sub:\(sub.id):\(AppDateFormatters.isoDate.string(from: charge))",
                kind: .subscription,
                title: sub.serviceName,
                body: "\(amountText(sub.amount, sub.currency)) · \(when)",
                date: charge,
                route: .subscription(id: sub.id)
            ))
        }

        for debt in debts where debt.isOpen && debt.balance != 0 {
            guard let raw = debt.dueDate, let due = AppDateFormatters.day(raw, calendar: calendar) else { continue }
            let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
            let overdue = debt.isOverdue || days < 0
            guard overdue || days <= debtDaysAhead else { continue }
            let when: String
            if overdue {
                when = String(localized: "notifications.debt.overdue")
            } else if days == 0 {
                when = String(localized: "notifications.debt.dueToday")
            } else if days == 1 {
                when = String(localized: "notifications.debt.dueTomorrow")
            } else {
                when = String(format: String(localized: "notifications.debt.dueOn %@"), AppDateFormatters.dayMonth.string(from: due))
            }
            let direction = debt.direction == .iOwe
                ? String(localized: "debts.direction.iOwe")
                : String(localized: "debts.direction.owedToMe")
            dated.append(NotificationFeedItem(
                id: "debt:\(debt.accountId):\(raw):\(overdue ? "overdue" : "due")",
                kind: .debt,
                title: debt.name,
                body: "\(direction) \(amountText(abs(debt.balance), debt.currency)) · \(when)",
                date: due,
                route: .debt(accountId: debt.accountId),
                isUrgent: overdue
            ))
        }

        dated.sort { a, b in
            if a.isUrgent != b.isUrgent { return a.isUrgent }
            if a.date != b.date { return a.date < b.date }
            return a.id < b.id
        }
        return out + dated
    }

    // MARK: - History

    /// The pushes of the last `historyDays`, newest first. A «давно не
    /// записывали» nudge only counts on its own day.
    static func historyItems(
        _ rows: [NotificationLogRow],
        now: Date = Date(),
        calendar: Calendar = AppDateFormatters.localCalendar
    ) -> [NotificationFeedItem] {
        let start = calendar.date(byAdding: .day, value: -historyDays, to: now) ?? now
        let items = rows.compactMap { row -> NotificationFeedItem? in
            guard let sent = AppDateFormatters.parseTimestamp(row.sentAt), sent >= start else { return nil }
            let kind = kind(of: row.notificationType)
            if kind == .inactivity, !calendar.isDate(sent, inSameDayAs: now) { return nil }

            let title: String
            let body: String?
            if kind == .weeklyDigest {
                title = String(localized: "notifications.weeklyDigest.title")
                body = String(localized: "notifications.weeklyDigest.body")
            } else if let message = row.message, let text = text(fromHTML: message) {
                title = text.title
                body = text.body
            } else {
                return nil
            }
            return NotificationFeedItem(id: "log:\(row.id)", kind: kind, title: title, body: body, date: sent, route: route(for: kind))
        }
        return items.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
    }

    static func kind(of type: String) -> NotificationFeedItem.Kind {
        switch type {
        case "large_expense": .largeExpense
        case "budget_warning", "budget_exceeded": .budget
        case "weekly_pace": .weeklyPace
        case "inactivity": .inactivity
        case "savings_milestone": .savings
        case "weekly_digest": .weeklyDigest
        default: .other
        }
    }

    /// The same places the push itself opens (its `tab`).
    static func route(for kind: NotificationFeedItem.Kind) -> NotificationFeedItem.Route? {
        switch kind {
        case .largeExpense: .tab(.transactions)
        case .budget, .weeklyPace: .tab(.budgets)
        case .inactivity: .quickEntry
        case .savings: .screen(.savings)
        case .weeklyDigest: .screen(.journal)
        case .payments, .subscription, .debt, .other: nil
        }
    }

    /// The push's title and body, as `pushTextFromHtml` makes them on the
    /// server: tags dropped, the first line the title, the rest the body
    /// (here keeping its lines).
    /// The leading emoji of the title goes — the row has its own icon.
    static func text(fromHTML html: String) -> (title: String, body: String?)? {
        let plain = html
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
        var lines = plain.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let title = dropLeadingEmoji(lines.removeFirst())
        guard !title.isEmpty else { return nil }
        // Line by line, unlike the push: «Потрачено…», «Осталось…» and the
        // dates read better on their own lines in the feed.
        let body = lines
            .map { $0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) }
            .joined(separator: "\n")
        return (title, body.isEmpty ? nil : body)
    }

    private static func dropLeadingEmoji(_ text: String) -> String {
        let rest = text.drop { ch in
            ch.isWhitespace || ch.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
        }
        return String(rest)
    }

    // MARK: - Days and the badge

    /// History grouped by local day, newest day first.
    static func days(
        _ items: [NotificationFeedItem],
        calendar: Calendar = AppDateFormatters.localCalendar
    ) -> [(day: Date, items: [NotificationFeedItem])] {
        var order: [Date] = []
        var byDay: [Date: [NotificationFeedItem]] = [:]
        for item in items {
            let day = calendar.startOfDay(for: item.date)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(item)
        }
        return order.sorted(by: >).map { ($0, byDay[$0] ?? []) }
    }

    /// The bell's dot: a «Нужно внимание» row not seen yet, or a push
    /// after the feed was last open.
    static func hasUnseen(action: [NotificationFeedItem], history: [NotificationFeedItem], seen: NotificationFeedSeen) -> Bool {
        if action.contains(where: { !seen.actionIds.contains($0.id) }) { return true }
        guard let lastSeen = seen.lastSeen else { return !history.isEmpty }
        return history.contains { $0.date > lastSeen }
    }

    /// Whether this row was new when the feed opened (its dot).
    static func isNew(_ item: NotificationFeedItem, seen: NotificationFeedSeen) -> Bool {
        switch item.kind {
        case .payments, .subscription, .debt:
            return !seen.actionIds.contains(item.id)
        default:
            return seen.lastSeen.map { item.date > $0 } ?? true
        }
    }
}
