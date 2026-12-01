#if DEBUG
import SwiftUI

/// «Уведомления» over fixture pushes (the texts the server sends), for
/// the screenshot harness. No network.
struct UIHarnessNotificationsScreen: View {
    let empty: Bool

    init(empty: Bool) {
        self.empty = empty
        let now = Date()
        func stamp(daysAgo: Int, hour: Int, minute: Int) -> String {
            let calendar = AppDateFormatters.localCalendar
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            return AppDateFormatters.nowTimestamp(min(date, now.addingTimeInterval(-60)))
        }
        let rows: [NotificationLogRow] = empty ? [] : [
            NotificationLogRow(id: "h1", notificationType: "large_expense",
                               message: "💸 <b>Крупная трата</b>\n\n12 500 ₽ — 🛒 Продукты",
                               sentAt: stamp(daysAgo: 0, hour: 9, minute: 41)),
            NotificationLogRow(id: "h2", notificationType: "budget_warning",
                               message: "⚠️ <b>Бюджет «Еда» 80%</b>\n\nПотрачено: 32 000 ₽ из 40 000 ₽\nОсталось: 8 000 ₽\n1–31 декабря",
                               sentAt: stamp(daysAgo: 1, hour: 16, minute: 0)),
            NotificationLogRow(id: "h3", notificationType: "weekly_digest", message: nil, periodStart: "2026-11-23",
                               sentAt: stamp(daysAgo: 1, hour: 13, minute: 0)),
            NotificationLogRow(id: "h4", notificationType: "weekly_pace",
                               message: "📈 <b>Темп расходов выше нормы</b>\n\nПри текущем темпе расходы составят ~52 000 ₽ (130% от лимита 40 000 ₽)",
                               sentAt: stamp(daysAgo: 4, hour: 17, minute: 0)),
            NotificationLogRow(id: "h5", notificationType: "savings_milestone",
                               message: "🎯 <b>Цель «Отпуск»</b>\n\nНакоплено: 50% — 75 000 ₽ из 150 000 ₽",
                               sentAt: stamp(daysAgo: 6, hour: 12, minute: 0)),
        ]
        let lastSeen = AppDateFormatters.parseTimestamp(stamp(daysAgo: 1, hour: 14, minute: 0))
        NotificationFeedStore.shared.useFixture(rows, seen: NotificationFeedSeen(lastSeen: lastSeen, actionIds: []))
    }

    var body: some View {
        NavigationStack {
            NotificationFeedView()
        }
    }
}
#endif
