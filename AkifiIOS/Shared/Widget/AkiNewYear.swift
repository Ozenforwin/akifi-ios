import Foundation

// New Year (device request 2026-12-06: «новогоднюю иконку и виджет»): Аки
// wears a Santa hat through the holidays, and the «Новый год» widget counts
// the days down. Pure, by the device's own calendar; strings live in both
// bundles like the rest of `AkiCopy`.

/// When Аки wears the hat.
enum AkiSeason {
    /// The last day of the January holidays with the hat on.
    static let lastHolidayDay = 10

    /// 1 December … 10 January.
    static func wearsHat(on date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return false }
        return month == 12 || (month == 1 && day <= lastHolidayDay)
    }
}

/// What the «Новый год» widget says on a given day.
struct AkiNewYearCard: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Days until 1 January (≥ 2: 31 December is `eve`).
        case countdown(days: Int)
        /// 31 December.
        case eve
        /// 1 … 10 January of `year`.
        case holidays(year: Int)
    }

    let phase: Phase
    var mood: AkiMood
    var label: String
    var big: String
    var caption: String
    /// The Lock Screen line.
    var inline: String

    var isCountdown: Bool {
        if case .countdown = phase { return true }
        return false
    }
}

enum AkiNewYear {
    static func phase(on date: Date, calendar: Calendar = .current) -> AkiNewYearCard.Phase {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return .countdown(days: 2) }
        if month == 12, day == 31 { return .eve }
        if month == 1, day <= AkiSeason.lastHolidayDay { return .holidays(year: year) }
        guard let newYear = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else {
            return .countdown(days: 2)
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: newYear).day ?? 2
        return .countdown(days: max(days, 2))
    }

    static func card(on date: Date, calendar: Calendar = .current) -> AkiNewYearCard {
        let phase = phase(on: date, calendar: calendar)
        switch phase {
        case .countdown(let days):
            let count = AkiCopy.days(days)
            return AkiNewYearCard(
                phase: phase,
                mood: days <= 7 ? .happy : .calm,
                label: String(localized: "aki.ny.label", defaultValue: "До Нового года"),
                big: count,
                caption: caption(days: days),
                inline: String(format: String(localized: "aki.ny.inline", defaultValue: "До Нового года %@"), count)
            )
        case .eve:
            return AkiNewYearCard(
                phase: phase,
                mood: .happy,
                label: String(localized: "aki.ny.eve.label", defaultValue: "Новый год"),
                big: String(localized: "aki.ny.eve.big", defaultValue: "Сегодня!"),
                caption: String(localized: "aki.ny.eve.caption", defaultValue: "С наступающим!"),
                inline: String(localized: "aki.ny.eve.inline", defaultValue: "Новый год сегодня!")
            )
        case .holidays(let year):
            let greeting = String(localized: "aki.ny.holidays.label", defaultValue: "С Новым годом!")
            return AkiNewYearCard(
                phase: phase,
                mood: .happy,
                label: greeting,
                // «2027», not «2 027».
                big: String(year),
                caption: String(localized: "aki.ny.holidays.caption", defaultValue: "Пусть год будет щедрым"),
                inline: greeting
            )
        }
    }

    /// What Аки says while counting: far off, saving up, the gift list,
    /// the last week.
    static func caption(days: Int) -> String {
        switch days {
        case ...7: String(localized: "aki.ny.caption.final", defaultValue: "Финишная прямая — подарки куплены?")
        case ...30: String(localized: "aki.ny.caption.gifts", defaultValue: "Самое время составить список подарков")
        case ...60: String(localized: "aki.ny.caption.save", defaultValue: "Пора откладывать на праздник")
        default: String(localized: "aki.ny.caption.far", defaultValue: "Аки уже считает дни")
        }
    }

    /// The next `count` local midnights — the countdown changes at each.
    static func midnights(after date: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        var result: [Date] = []
        var day = calendar.startOfDay(for: date)
        for _ in 0..<count {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            result.append(next)
            day = next
        }
        return result
    }
}
