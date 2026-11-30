import Foundation

/// The operation lists (1.6.1, Vladimir: «переработай карточки транзакций»):
/// rows grouped by day under «Сегодня / Вчера / Пятница, 27 ноября» with the
/// day's total, one row per operation. Pure, unit-tested.
struct TransactionDayGroup: Identifiable {
    /// `yyyy-MM-dd`, the rows' `date`.
    let day: String
    let transactions: [Transaction]
    var id: String { day }
}

enum TransactionDayGrouping {
    /// Rows grouped by `date`, groups and rows in the order given (lists
    /// arrive newest first).
    static func groups(_ transactions: [Transaction]) -> [TransactionDayGroup] {
        var order: [String] = []
        var byDay: [String: [Transaction]] = [:]
        for tx in transactions {
            if byDay[tx.date] == nil { order.append(tx.date) }
            byDay[tx.date, default: []].append(tx)
        }
        return order.map { TransactionDayGroup(day: $0, transactions: byDay[$0] ?? []) }
    }

    /// An expense paid from another account («Оплачено с») is three rows:
    /// the expense and the two transfer legs. While the expense is in the
    /// list it says «из IBT BANK» itself — its legs are dropped (2 rows →
    /// 1). A leg whose expense isn't in the list (the payer's own card)
    /// stays: it's the only trace there.
    static func hidingCoveredAutoTransferLegs(_ transactions: [Transaction]) -> [Transaction] {
        let covered = Set(transactions.lazy
            .filter { $0.transferGroupId == nil }
            .compactMap(\.autoTransferGroupId))
        guard !covered.isEmpty else { return transactions }
        return transactions.filter { tx in
            guard tx.isAutoTransferLeg, let group = tx.autoTransferGroupId else { return true }
            return !covered.contains(group)
        }
    }

    /// Income − expense of the day's rows as the totals count them
    /// (Settings → «Итоги»); a transfer between the list's accounts is 0.
    static func dayNet(
        _ transactions: [Transaction],
        amountInBase: (Transaction) -> Int64,
        role: (Transaction) -> TotalsRole?
    ) -> Int64 {
        transactions.reduce(Int64(0)) { net, tx in
            guard let counted = role(tx) else { return net }
            let amount = abs(amountInBase(tx))
            return counted.direction == .income ? net + amount : net - amount
        }
    }

    /// «Сегодня», «Вчера», «Пятница, 27 ноября» (with the year when it isn't
    /// this one).
    static func title(
        for day: String,
        now: Date = Date(),
        calendar: Calendar = AppDateFormatters.localCalendar
    ) -> String {
        guard let date = AppDateFormatters.isoDate.date(from: day) else { return day }
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "date.today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "date.yesterday")
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let text = (sameYear ? AppDateFormatters.weekdayDayMonth : AppDateFormatters.weekdayDayMonthYear).string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
