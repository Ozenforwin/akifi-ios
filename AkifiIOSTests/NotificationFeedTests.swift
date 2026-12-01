import XCTest
@testable import AkifiIOS

/// «Уведомления» (2026-12-01): the live rows, the push history, the
/// bell's dot.
final class NotificationFeedTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func iso(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private func stamp(_ date: Date) -> String { AppDateFormatters.nowTimestamp(date) }

    private func sub(_ id: String, next: Date?, status: SubscriptionTrackerStatus = .active) -> SubscriptionTracker {
        SubscriptionTracker(id: id, userId: "u", serviceName: "S-\(id)", amount: 799_00, currency: "RUB",
                            billingPeriod: .monthly, startDate: "2026-01-01",
                            nextPaymentDate: next.map(iso), status: status)
    }

    private func debt(_ id: String, balance: Int64 = 5_000_00, due: Date?, overdue: Bool = false, closed: Bool = false) -> DebtEntry {
        DebtEntry(accountId: id, name: "D-\(id)", icon: nil, color: nil, currency: "RUB", balance: balance,
                  contact: nil, dueDate: due.map(iso), remind: true, note: nil,
                  closedAt: closed ? "2026-11-28T10:00:00Z" : nil, hasDetails: true, isOverdue: overdue, createdAt: nil)
    }

    private func actions(payments: [Date] = [], subs: [SubscriptionTracker] = [], debts: [DebtEntry] = [], now: Date) -> [NotificationFeedItem] {
        NotificationFeed.actionItems(paymentDates: payments, subscriptions: subs, debts: debts,
                                     amountText: { minor, _ in "\(minor / 100)" }, now: now, calendar: calendar)
    }

    // MARK: - Нужно внимание

    func testSubscriptionsChargedTodayOrTomorrowOnly() {
        let now = date(1, 9)
        let items = actions(subs: [
            sub("today", next: date(1)),
            sub("tomorrow", next: date(2)),
            sub("later", next: date(3)),
            sub("paused", next: date(1), status: .paused),
        ], now: now)
        XCTAssertEqual(items.map(\.route), [.subscription(id: "today"), .subscription(id: "tomorrow")])
        XCTAssertTrue(items[0].body?.hasPrefix("799 · ") == true, items[0].body ?? "")
    }

    func testDebtsDueWithinThreeDaysOrOverdue() {
        let now = date(1, 9)
        let items = actions(debts: [
            debt("in3", due: date(4)),
            debt("in4", due: date(5)),
            debt("late", due: date(28, month: 11), overdue: true),
            debt("closed", due: date(2), closed: true),
            debt("settled", balance: 0, due: date(2)),
            debt("nodate", due: nil),
        ], now: now)
        // Overdue first, then by date.
        XCTAssertEqual(items.map(\.route), [.debt(accountId: "late"), .debt(accountId: "in3")])
        XCTAssertTrue(items[0].isUrgent)
        XCTAssertFalse(items[1].isUrgent)
    }

    func testPaymentsComeFirstAndTheirIdChangesWithANewPayment() {
        let now = date(1, 9)
        let one = actions(payments: [date(1, 8)], subs: [sub("today", next: date(1))], now: now)
        XCTAssertEqual(one.first?.route, .payments)
        let two = actions(payments: [date(1, 8), date(1, 8, month: 12).addingTimeInterval(600)], now: now)
        XCTAssertNotEqual(one.first?.id, two.first?.id, "a new payment makes the row new again")
    }

    // MARK: - History

    func testHistoryMapsTypesToTheirScreensNewestFirst() {
        let now = date(10, 18)
        let rows = [
            NotificationLogRow(id: "1", notificationType: "large_expense", message: "💸 <b>Крупная трата</b>\n\n12 500 ₽ — 🛒 Продукты", sentAt: stamp(date(10, 9))),
            NotificationLogRow(id: "2", notificationType: "budget_warning", message: "⚠️ <b>Бюджет 80%</b>\n\nПотрачено: 1\nОсталось: 2", sentAt: stamp(date(9, 9))),
            NotificationLogRow(id: "3", notificationType: "weekly_digest", message: nil, periodStart: "2026-11-30", sentAt: stamp(date(8, 9))),
            NotificationLogRow(id: "4", notificationType: "savings_milestone", message: "🎯 <b>Цель</b>\n\n50%", sentAt: stamp(date(7, 9))),
        ]
        let items = NotificationFeed.historyItems(rows, now: now, calendar: calendar)
        XCTAssertEqual(items.map(\.id), ["log:1", "log:2", "log:3", "log:4"])
        XCTAssertEqual(items.map(\.route), [.tab(.transactions), .tab(.budgets), .screen(.journal), .screen(.savings)])
        XCTAssertEqual(items[0].title, "Крупная трата")
        XCTAssertEqual(items[0].body, "12 500 ₽ — 🛒 Продукты")
        XCTAssertEqual(items[1].body, "Потрачено: 1\nОсталось: 2")
    }

    func testInactivityOnlyOnItsDayAndOldRowsDropped() {
        let now = date(10, 18)
        let rows = [
            NotificationLogRow(id: "today", notificationType: "inactivity", message: "📝 <b>Давно не записывали</b>\n\nx", sentAt: stamp(date(10, 9))),
            NotificationLogRow(id: "old", notificationType: "inactivity", message: "📝 <b>Давно не записывали</b>\n\nx", sentAt: stamp(date(9, 9))),
            NotificationLogRow(id: "ancient", notificationType: "large_expense", message: "<b>x</b>", sentAt: stamp(date(1, 9, month: 10))),
            NotificationLogRow(id: "blank", notificationType: "large_expense", message: "  ", sentAt: stamp(date(10, 9))),
        ]
        let items = NotificationFeed.historyItems(rows, now: now, calendar: calendar)
        XCTAssertEqual(items.map(\.id), ["log:today"])
        XCTAssertEqual(items.first?.route, .quickEntry)
    }

    func testTextFromHTMLMatchesTheServersPushText() {
        let text = NotificationFeed.text(fromHTML: "🔴 <b>Бюджет «Еда» 100%</b>\n\nПотрачено: 5 &amp; 6\n\n💡 Совет")
        XCTAssertEqual(text?.title, "Бюджет «Еда» 100%")
        XCTAssertEqual(text?.body, "Потрачено: 5 & 6\n💡 Совет")
        XCTAssertNil(NotificationFeed.text(fromHTML: "<b></b>"))
        XCTAssertNil(NotificationFeed.text(fromHTML: "🔔"), "an emoji alone is no title")
    }

    func testRowDecodesThePayloadAndSurvivesAnOddOne() throws {
        let json = """
        [{"id":"a","notification_type":"large_expense","payload":{"message":"<b>T</b>\\nB"},"sent_at":"2026-11-30T10:00:07.228893+00:00"},
         {"id":"b","notification_type":"weekly_digest","payload":{"period_start":"2026-11-23"},"sent_at":"2026-11-30T06:00:05+00:00"},
         {"id":"c","notification_type":"other","payload":"text","sent_at":"2026-11-30T06:00:05+00:00"}]
        """
        let rows = try JSONDecoder().decode([NotificationLogRow].self, from: Data(json.utf8))
        XCTAssertEqual(rows.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(rows[0].message, "<b>T</b>\nB")
        XCTAssertEqual(rows[1].periodStart, "2026-11-23")
        XCTAssertNil(rows[2].message)
        XCTAssertNotNil(AppDateFormatters.parseTimestamp(rows[0].sentAt))
    }

    // MARK: - Days and the dot

    func testDaysGroupNewestFirst() {
        let items = [
            NotificationFeedItem(id: "a", kind: .other, title: "a", body: nil, date: date(10, 9), route: nil),
            NotificationFeedItem(id: "b", kind: .other, title: "b", body: nil, date: date(10, 8), route: nil),
            NotificationFeedItem(id: "c", kind: .other, title: "c", body: nil, date: date(8, 9), route: nil),
        ]
        let days = NotificationFeed.days(items, calendar: calendar)
        XCTAssertEqual(days.map { $0.items.map(\.id) }, [["a", "b"], ["c"]])
    }

    func testDotForNewPushOrUnseenActionRow() {
        let push = NotificationFeedItem(id: "log:1", kind: .largeExpense, title: "t", body: nil, date: date(10, 9), route: nil)
        let due = NotificationFeedItem(id: "sub:x:2026-12-10", kind: .subscription, title: "s", body: nil, date: date(10), route: nil)

        XCTAssertTrue(NotificationFeed.hasUnseen(action: [], history: [push], seen: NotificationFeedSeen()))
        XCTAssertFalse(NotificationFeed.hasUnseen(action: [], history: [], seen: NotificationFeedSeen()))

        let seenBefore = NotificationFeedSeen(lastSeen: date(10, 8), actionIds: [])
        XCTAssertTrue(NotificationFeed.hasUnseen(action: [], history: [push], seen: seenBefore))
        XCTAssertTrue(NotificationFeed.isNew(push, seen: seenBefore))

        let seenAfter = NotificationFeedSeen(lastSeen: date(10, 10), actionIds: [due.id])
        XCTAssertFalse(NotificationFeed.hasUnseen(action: [due], history: [push], seen: seenAfter))
        XCTAssertFalse(NotificationFeed.isNew(due, seen: seenAfter))
        XCTAssertTrue(NotificationFeed.hasUnseen(action: [due], history: [push], seen: seenBefore))
    }

    // MARK: - Store

    @MainActor
    func testStoreParsesTheHistoryOncePerFetchAndDay() async {
        let store = NotificationFeedStore()
        store.defaults = UserDefaults(suiteName: "NotificationFeedTests.cache")!
        let now = Date()
        let first = NotificationLogRow(id: "1", notificationType: "large_expense", message: "<b>A</b>", sentAt: stamp(now))
        let second = NotificationLogRow(id: "2", notificationType: "large_expense", message: "<b>B</b>", sentAt: stamp(now))
        store.remote = .init(fetch: { _ in [first] }, currentUserId: { "u1" })
        await store.refresh()

        let items = store.historyItems(now: now)
        XCTAssertEqual(items, NotificationFeed.historyItems([first], now: now))
        XCTAssertEqual(store.historyItems(now: now.addingTimeInterval(1)), items, "the same rows and day: the parsed items")

        store.remote = .init(fetch: { _ in [first, second] }, currentUserId: { "u1" })
        await store.refresh()
        XCTAssertEqual(store.historyItems(now: now).map(\.id), ["log:1", "log:2"], "new rows are parsed again")

        store.reset()
        XCTAssertEqual(store.historyItems(now: now), [], "nothing of the user after sign-out")
    }


    @MainActor
    func testStoreKeepsSeenPerUserAndResets() async {
        let defaults = UserDefaults(suiteName: "NotificationFeedTests")!
        defaults.removePersistentDomain(forName: "NotificationFeedTests")
        let store = NotificationFeedStore()
        store.defaults = defaults
        let row = NotificationLogRow(id: "1", notificationType: "large_expense", message: "<b>T</b>", sentAt: stamp(Date()))
        store.remote = .init(fetch: { _ in [row] }, currentUserId: { "u1" })

        await store.refresh()
        XCTAssertEqual(store.rows, [row])
        XCTAssertTrue(store.hasLoaded)
        store.markSeen(actionIds: ["a"], now: date(1))
        XCTAssertEqual(store.seen.actionIds, ["a"])

        store.remote = .init(fetch: { _ in [] }, currentUserId: { "u2" })
        await store.refresh()
        XCTAssertEqual(store.rows, [])
        XCTAssertEqual(store.seen, NotificationFeedSeen(), "another user starts with nothing seen")

        store.remote = .init(fetch: { _ in throw URLError(.notConnectedToInternet) }, currentUserId: { "u1" })
        await store.refresh()
        XCTAssertEqual(store.seen.actionIds, ["a"], "the first user's seen state came back from disk")
        XCTAssertTrue(store.loadFailed)

        store.reset()
        XCTAssertEqual(store.rows, [])
        XCTAssertFalse(store.hasLoaded)
    }
}
