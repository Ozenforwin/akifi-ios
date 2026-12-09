import Foundation

// What each Аки widget says — mood, numbers and words — as plain values,
// so the wording and the states are unit-tested and the views only lay
// them out. Strings live in BOTH bundles (the app's catalog and the widget
// extension's `Localizable.strings`): this file is compiled into each.

/// A small widget's content (design «Small — лимит, стрик, баланс»).
struct AkiCard: Equatable, Sendable {
    var mood: AkiMood
    var label: String
    var big: String
    var caption: String
    /// 0…1; nil hides the bar.
    var progress: Double?
    var foot: String
    /// Stars and a moon behind the text (the night / empty card).
    var stars = false
    var deepLink = "akifi://home"
    /// The widget's own colour on an ordinary day (see `AkiPalette.home`).
    var homePalette: AkiPalette?

    /// A mood with something to say colours the card; a calm day leaves
    /// the widget in its own colour.
    var palette: AkiPalette {
        mood == .calm ? (homePalette ?? AkiPalette.palette(.calm)) : AkiPalette.palette(mood)
    }
}

enum AkiCopy {
    // MARK: Pieces

    /// Non-breaking inside: «1 250 ₽» never leaves its «₽» alone on the
    /// next line (it did in the first renders).
    static func money(_ minor: Int64, _ s: SharedSnapshot, sign: WidgetMoney.Sign = .negativeOnly) -> String {
        WidgetMoney.format(minor, symbol: s.baseCurrencySymbol, decimals: s.baseCurrencyDecimals, sign: sign)
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// The number alone — «450» in «450 из 1 200 ₽».
    static func number(_ minor: Int64, _ s: SharedSnapshot) -> String {
        WidgetMoney.format(minor, symbol: "", decimals: s.baseCurrencyDecimals)
            .replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// «450 из 1 200 ₽».
    static func spentOfLimit(_ spent: Int64, _ limit: Int64, _ s: SharedSnapshot) -> String {
        String(format: String(localized: "aki.limit.foot", defaultValue: "%1$@ из %2$@"), number(spent, s), money(limit, s))
    }

    /// «12 дней» (plural forms in the catalogs).
    static func days(_ n: Int) -> String {
        String(localized: "aki.days \(n)")
    }

    /// «3 ч» / «45 мин» until midnight.
    static func timeLeft(minutes: Int) -> String {
        minutes >= 60
            ? String(format: String(localized: "aki.hours", defaultValue: "%lld ч"), minutes / 60)
            : String(format: String(localized: "aki.minutes", defaultValue: "%lld мин"), max(minutes, 1))
    }

    /// «2 ч 53 мин».
    static func timeLeftLong(minutes: Int) -> String {
        guard minutes >= 60, minutes % 60 != 0 else { return timeLeft(minutes: minutes) }
        return timeLeft(minutes: (minutes / 60) * 60) + " " + timeLeft(minutes: minutes % 60)
    }

    // MARK: Small cards

    /// Settings → «Виджеты» (where «Настроить» leads).
    static let settingsLink = "akifi://settings/widgets"
    /// «Смотреть достижения» on the milestone widget: the achievements
    /// screen over the current tab (`AppScreen.achievements`).
    static let achievementsLink = "akifi://achievements"

    /// «перерасход 338 480 ₫»; empty when spent exactly to the limit.
    static func overspend(_ exhausted: AkiDay.Exhausted, _ s: SharedSnapshot) -> String {
        exhausted.overspend > 0
            ? String(format: String(localized: "aki.norm.overspend", defaultValue: "перерасход %@"), money(exhausted.overspend, s))
            : ""
    }

    /// «Бюджет «Байк» исчерпан» / «Месячная норма исчерпана».
    static func exhaustedLine(_ exhausted: AkiDay.Exhausted) -> String {
        if let name = exhausted.name {
            return String(format: String(localized: "aki.head.exhausted.budget", defaultValue: "Бюджет «%@» исчерпан"), name)
        }
        return String(localized: "aki.head.exhausted.custom", defaultValue: "Месячная норма исчерпана")
    }

    /// «потрачено 450 из 1 200 ₽».
    static func spentOfNorm(_ spent: Int64, _ limit: Int64, _ s: SharedSnapshot) -> String {
        String(format: String(localized: "aki.norm.spentOf", defaultValue: "потрачено %1$@ из %2$@"), number(spent, s), money(limit, s))
    }

    /// «Лимит на сегодня».
    static func limitCard(_ s: SharedSnapshot, day: AkiDay) -> AkiCard {
        let mood = AkiMoodResolver.mood(for: day, on: .limit)
        let label = String(localized: "aki.limit.label", defaultValue: "На сегодня")
        if let exhausted = day.exhausted {
            // Calm words for a budget that stays used up for days: no red.
            return AkiCard(
                mood: mood, label: label,
                big: String(localized: "aki.norm.exhausted.big", defaultValue: "Исчерпан"),
                caption: exhausted.name.map {
                    String(format: String(localized: "aki.norm.exhausted.budget", defaultValue: "бюджет «%@»"), $0)
                } ?? String(localized: "aki.norm.exhausted.custom", defaultValue: "месячная норма"),
                progress: 1, foot: overspend(exhausted, s), deepLink: "akifi://budgets"
            )
        }
        guard let limit = day.limit, let remaining = day.remaining else {
            return AkiCard(
                mood: mood == .worried || mood == .broke ? .calm : mood, label: label, big: "—",
                caption: String(localized: "aki.norm.notSet.cap", defaultValue: "норма на день не задана"),
                progress: nil,
                foot: String(localized: "aki.norm.setUp", defaultValue: "Настроить"),
                deepLink: settingsLink
            )
        }
        let caption: String
        if remaining < 0 {
            caption = String(localized: "aki.limit.cap.broke", defaultValue: "сверх лимита. завтра пересчитаю")
        } else if day.utilization >= AkiMoodResolver.worriedFrom {
            caption = String(localized: "aki.limit.cap.worried", defaultValue: "притормози, почти всё")
        } else if day.spent == 0 {
            caption = String(localized: "aki.limit.cap.untouched", defaultValue: "ни одной траты — красота")
        } else {
            caption = String(localized: "aki.limit.cap.calm", defaultValue: "можно ещё потратить")
        }
        return AkiCard(
            mood: mood, label: label, big: money(remaining, s), caption: caption,
            progress: limit > 0 ? min(Double(day.spent) / Double(limit), 1) : (day.spent > 0 ? 1 : 0),
            foot: spentOfLimit(day.spent, limit, s),
            deepLink: "akifi://budgets"
        )
    }

    /// «Стрик».
    static func streakCard(day: AkiDay) -> AkiCard {
        var card = plainStreakCard(day: day)
        card.homePalette = .home(.streak)
        return card
    }

    private static func plainStreakCard(day: AkiDay) -> AkiCard {
        let mood = AkiMoodResolver.mood(for: day, on: .streak)
        let streak = day.streak
        let label = String(localized: "aki.streak.label", defaultValue: "Стрик")

        if let milestone = streak.milestoneToday {
            return AkiCard(
                mood: .party, label: String(localized: "aki.streak.milestone.label", defaultValue: "Новая веха"),
                big: days(milestone) + "!",
                caption: String(localized: "aki.streak.milestone.cap", defaultValue: "день за днём"),
                progress: 1,
                foot: streak.nextMilestone > milestone
                    ? String(format: String(localized: "aki.streak.milestone.next", defaultValue: "дальше — %lld"), streak.nextMilestone)
                    : ""
            )
        }
        if streak.atRisk, day.isEvening {
            return AkiCard(
                mood: .nudge,
                label: String(format: String(localized: "aki.streak.risk.label", defaultValue: "Стрик · %@"), days(streak.days)),
                big: timeLeft(minutes: day.minutesLeft),
                caption: String(localized: "aki.streak.risk.cap", defaultValue: "запиши трату или отметь день без трат"),
                progress: 0,
                foot: String(localized: "aki.streak.risk.foot", defaultValue: "заморозок нет")
            )
        }
        if streak.days == 0 {
            let paused = streak.brokenRun > 0
            return AkiCard(
                mood: mood, label: label, big: paused ? days(streak.brokenRun) : "0",
                caption: paused
                    ? String(localized: "aki.streak.paused.cap", defaultValue: "серия на паузе · верни её в Akifi")
                    : String(localized: "aki.streak.zero.cap", defaultValue: "запиши трату — начнём стрик"),
                progress: 0,
                foot: streak.best > 0
                    ? String(format: String(localized: "aki.streak.best", defaultValue: "рекорд %@"), days(streak.best))
                    : ""
            )
        }
        let left = max(streak.nextMilestone - streak.days, 0)
        return AkiCard(
            mood: mood, label: label, big: days(streak.days),
            caption: streak.recordedToday
                ? String(localized: "aki.streak.cap", defaultValue: "подряд ведёшь учёт")
                : streak.frozenSinceLast.isEmpty
                    ? String(localized: "aki.streak.cap.pending", defaultValue: "подряд. отметь и сегодня")
                    : String(localized: "aki.streak.cap.frozen", defaultValue: "заморозка сохранила серию"),
            progress: streak.progress,
            foot: streak.freezes > 0
                ? (left > 0
                    ? String(format: String(localized: "aki.streak.freezes", defaultValue: "❄️ %lld · до вехи %@"), streak.freezes, days(left))
                    : "❄️ \(streak.freezes)")
                : left > 0
                    ? String(format: String(localized: "aki.streak.toMilestone", defaultValue: "до вехи %@"), days(left))
                    : ""
        )
    }

    /// «Баланс».
    static func balanceCard(_ s: SharedSnapshot, day: AkiDay) -> AkiCard {
        var card = plainBalanceCard(s, day: day)
        card.homePalette = .home(.balance)
        return card
    }

    private static func plainBalanceCard(_ s: SharedSnapshot, day: AkiDay) -> AkiCard {
        let mood = AkiMoodResolver.mood(for: day, on: .balance)
        let label = String(localized: "aki.balance.label", defaultValue: "Баланс")
        let accounts = String(localized: "aki.accounts \(s.accountCount)")
        if day.balanceHidden {
            return AkiCard(
                mood: .peek, label: label, big: WidgetMoney.hidden,
                caption: String(format: String(localized: "aki.balance.hidden.cap", defaultValue: "%@ · скрыто"), accounts),
                progress: nil,
                foot: String(localized: "aki.balance.hidden.foot", defaultValue: "открой, чтобы увидеть")
            )
        }
        let net = day.income - day.expense
        return AkiCard(
            mood: mood, label: label, big: money(s.totalBalance, s), caption: accounts, progress: nil,
            foot: net != 0
                ? String(format: String(localized: "aki.balance.today", defaultValue: "сегодня %@"),
                         money(abs(net), s, sign: net > 0 ? .plus : .minus))
                : ""
        )
    }

    /// «Сегодня» (day summary).
    static func dayCard(_ s: SharedSnapshot, day: AkiDay) -> AkiCard {
        var card = plainDayCard(s, day: day)
        card.homePalette = .home(.day)
        return card
    }

    private static func plainDayCard(_ s: SharedSnapshot, day: AkiDay) -> AkiCard {
        let mood = AkiMoodResolver.mood(for: day, on: .day)
        let label = String(localized: "aki.day.label", defaultValue: "Сегодня")
        let net = day.income - day.expense
        let foot = (day.income > 0 && day.expense > 0)
            ? String(format: String(localized: "aki.day.net", defaultValue: "итог дня %@"),
                     money(abs(net), s, sign: net >= 0 ? .plus : .minus))
            : ""
        if day.income > 0 {
            return AkiCard(
                mood: mood, label: label, big: money(day.income, s, sign: .plus),
                caption: day.expense > 0
                    ? String(format: String(localized: "aki.day.cap.both", defaultValue: "доход! расход %@"), money(day.expense, s))
                    : String(localized: "aki.day.cap.income", defaultValue: "доход! трат пока нет"),
                progress: nil, foot: foot
            )
        }
        if day.expense > 0 {
            return AkiCard(
                mood: mood, label: label, big: money(day.expense, s, sign: .minus),
                caption: String(localized: "aki.day.cap.expense", defaultValue: "потрачено за день"),
                progress: nil, foot: foot
            )
        }
        return AkiCard(
            mood: mood, label: label, big: money(0, s),
            caption: String(localized: "aki.day.cap.none", defaultValue: "пока без записей"),
            progress: nil, foot: ""
        )
    }

    /// No snapshot: Аки sleeps until the app is opened (rule 1).
    static var emptyCard: AkiCard {
        AkiCard(
            mood: .sleepy, label: "Akifi",
            big: String(localized: "aki.empty.big", defaultValue: "Открой Akifi"),
            caption: String(localized: "aki.empty.cap", defaultValue: "и я проснусь"),
            progress: nil,
            foot: String(localized: "aki.empty.foot", defaultValue: "нет данных"),
            stars: true
        )
    }

    // MARK: «Сегодня» (medium / large / Lock Screen)

    /// The line Аки says on the medium and large widgets.
    static func headline(_ s: SharedSnapshot, day: AkiDay, mood: AkiMood) -> String {
        let streak = day.streak
        switch mood {
        case .party:
            return String(format: String(localized: "aki.head.party", defaultValue: "Веха: %@ подряд!"), days(streak.days))
        case .nudge:
            return String(format: String(localized: "aki.head.nudge", defaultValue: "Сегодня ещё нет записей. Отметь день — и серия %@ продолжится"), days(streak.days))
        default:
            break
        }
        if let exhausted = day.exhausted {
            return exhaustedLine(exhausted)
        }
        guard day.limit != nil, let remaining = day.remaining else {
            return String(localized: "aki.norm.notSet", defaultValue: "Норма не задана")
        }
        if remaining < 0 {
            return String(format: String(localized: "aki.head.broke", defaultValue: "Лимит пробит на %@. Завтра пересчитаю"), money(-remaining, s))
        }
        if mood == .sleepy {
            return String(localized: "aki.head.sleepy", defaultValue: "День закрыт в лимите. Спокойной ночи")
        }
        if day.utilization >= AkiMoodResolver.worriedFrom {
            return String(format: String(localized: "aki.head.worried", defaultValue: "Осталось %@. Может, сегодня без кофе?"), money(remaining, s))
        }
        return String(format: String(localized: "aki.head.calm", defaultValue: "Можно ещё %@ сегодня"), money(remaining, s))
    }

    /// «потрачено 450 из 1 200 ₽ · стрик 12 дней» / «перерасход 338 480 ₫ ·
    /// …» / «сегодня потрачено 450 ₽ · …» without a norm.
    static func meta(_ s: SharedSnapshot, day: AkiDay) -> String {
        var parts: [String] = []
        if let exhausted = day.exhausted {
            let text = overspend(exhausted, s)
            if !text.isEmpty { parts.append(text) }
        } else if let limit = day.limit {
            parts.append(spentOfNorm(day.spent, limit, s))
        } else if day.expense > 0 {
            parts.append(String(format: String(localized: "aki.head.spent", defaultValue: "Сегодня потрачено %@"), money(day.expense, s)))
        }
        if day.streak.days > 0 {
            parts.append(String(format: String(localized: "aki.meta.streak", defaultValue: "стрик %@"), days(day.streak.days)))
        }
        return parts.joined(separator: " · ")
    }

    /// The Lock Screen's one line.
    static func inline(_ s: SharedSnapshot, day: AkiDay) -> String {
        if day.streak.atRisk, day.isEvening {
            return String(localized: "aki.inline.nudge", defaultValue: "Отметь сегодняшний день")
        }
        if let exhausted = day.exhausted {
            return exhausted.overspend > 0
                ? String(format: String(localized: "aki.inline.overspend", defaultValue: "Норма исчерпана · перерасход %@"), money(exhausted.overspend, s))
                : String(localized: "aki.lock.exhausted", defaultValue: "Норма исчерпана")
        }
        guard day.limit != nil, let remaining = day.remaining else {
            return String(format: String(localized: "aki.meta.streak", defaultValue: "стрик %@"), days(day.streak.days))
        }
        if remaining < 0 {
            return String(format: String(localized: "aki.inline.broke", defaultValue: "Сверх лимита на %@"), money(-remaining, s))
        }
        return String(format: String(localized: "aki.inline.calm", defaultValue: "Можно ещё %@ на сегодня"), money(remaining, s))
    }

    /// Whether the Lock Screen shows an amount (`inline`, the rectangular
    /// limit lines). The evening nudge and the streak line carry no money.
    static func lockScreenShowsMoney(day: AkiDay) -> Bool {
        guard !(day.streak.atRisk && day.isEvening) else { return false }
        if let exhausted = day.exhausted { return exhausted.overspend > 0 }
        return day.limit != nil && day.remaining != nil
    }

    /// The amount is redacted while the iPhone is locked (like the «Счёт»
    /// widget's money) — unless Settings → «Виджеты» says to show it.
    static func lockScreenRedacts(day: AkiDay) -> Bool {
        day.hidesAmountsWhenLocked && lockScreenShowsMoney(day: day)
    }

    // MARK: Week

    struct WeekDay: Equatable, Sendable, Identifiable {
        enum State: Sendable { case done, frozen, today, missed, future }
        let id: String
        /// «Пн».
        let label: String
        let state: State
    }

    /// Monday … Sunday of the week of `date`: recorded, today still open,
    /// missed, or ahead.
    static func week(_ s: SharedSnapshot, on date: Date, calendar: Calendar = SharedSnapshot.dayCalendar, locale: Locale = .current) -> [WeekDay] {
        var cal = calendar
        cal.firstWeekday = 2
        cal.locale = locale
        let today = cal.startOfDay(for: date)
        guard let start = cal.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }
        var recorded = Set(s.recentEntryDays ?? [])
        var frozen = Set(s.recentFrozenDays ?? [])
        // Payloads without the day list: the run still marks its days.
        let streak = AkiStreak.resolve(
            run: s.streakRun ?? s.currentStreak,
            lastDay: s.streakLastDay ?? (s.currentStreak > 0 ? s.effectiveDayKey : nil),
            best: 0, freezes: s.streakFreezes ?? 0, on: date, calendar: calendar
        )
        frozen.formUnion(streak.frozenSinceLast)
        if s.recentEntryDays == nil, streak.days > 0 {
            let offset = streak.recordedToday ? 0 : 1
            for i in 0..<min(streak.days, 7) {
                if let d = cal.date(byAdding: .day, value: -(i + offset), to: today) {
                    recorded.insert(SharedSnapshot.dayKey(for: d, calendar: calendar))
                }
            }
        }
        let symbols = cal.shortStandaloneWeekdaySymbols
        return (0..<7).compactMap { i in
            guard let d = cal.date(byAdding: .day, value: i, to: start) else { return nil }
            let key = SharedSnapshot.dayKey(for: d, calendar: calendar)
            let weekday = cal.component(.weekday, from: d)
            let label = symbols.indices.contains(weekday - 1) ? symbols[weekday - 1].capitalized(with: locale) : ""
            let state: WeekDay.State
            if recorded.contains(key) {
                state = .done
            } else if frozen.contains(key) {
                state = .frozen
            } else if d == today {
                state = .today
            } else {
                state = d < today ? .missed : .future
            }
            return WeekDay(id: key, label: label, state: state)
        }
    }
}
