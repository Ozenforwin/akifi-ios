import Foundation

// Pure presentation rules of the assistant chat (MessageBubbleView,
// ConversationListView). No SwiftUI here — the views map these to colours.

/// What a percentage in an answer's fact line means, so the bubble can draw
/// it honestly: a bar only for a level («35 % всех расходов», «осталось …
/// (40 %)»), an arrow only for a change, and red / green only when the line
/// says whether more is good or bad. Everything else stays neutral — a
/// growing savings rate must not look like an alarm.
enum AssistantFactMetric: Equatable, Sendable {
    /// A share or progress, drawn as a bar (0…100).
    case level(percent: Double, tone: Tone)
    /// A change against another period, drawn as an arrow.
    case change(percent: Double, isUp: Bool, tone: Tone)

    enum Tone: Equatable, Sendable {
        case good, warning, bad, neutral
    }

    static func classify(_ fact: String) -> AssistantFactMetric? {
        guard let match = fact.firstMatch(of: percentPattern) else { return nil }
        let number = Double(String(match.output.2).replacingOccurrences(of: ",", with: ".")) ?? 0
        let sign = match.output.1.map(String.init)
        let negative = sign == "-" || sign == "−"
        let line = fact.lowercased()

        // A level first: «X из Y (Z%)», «Z% всех расходов», a rate, progress.
        // A negative level draws an empty bar.
        if let tone = levelTone(line: line, percent: number, negative: negative) {
            return .level(percent: negative ? 0 : min(number, 100), tone: tone)
        }

        let isUp: Bool?
        if sign == "+" || containsAny(line, upWords) {
            isUp = true
        } else if negative || containsAny(line, downWords) {
            isUp = false
        } else {
            isUp = nil
        }
        if let isUp {
            return .change(percent: number, isUp: isUp, tone: changeTone(line: line, isUp: isUp))
        }
        return .level(percent: min(number, 100), tone: .neutral)
    }

    // MARK: - Rules

    /// An optional sign, a number, optional space, «%».
    nonisolated(unsafe) private static let percentPattern = /([+\-−])?\s?(\d{1,4}(?:[.,]\d+)?)\s?%/

    private static let upWords = ["рост", "вырос", "выше", "больше", "увелич", "📈", "↑",
                                  "increase", "grew", "higher", "aument", "subi"]
    private static let downWords = ["сниж", "снизил", "ниже", "меньше", "сократ", "упал", "📉", "↓",
                                    "decrease", "fell", "lower", "dropped", "baj", "disminu"]
    /// Subjects where more is better.
    private static let moreIsGood = ["доход", "зарплат", "сбереж", "накоплен", "income", "salary",
                                     "saving", "ingreso", "ahorro"]
    /// Subjects where more is worse. The server marks spending categories
    /// with 📈 / 📉 — every such line is about spending.
    private static let moreIsBad = ["расход", "трат", "потрач", "потрат", "покуп", "📈", "📉",
                                    "expense", "spend", "gasto"]

    private static func levelTone(line: String, percent: Double, negative: Bool) -> Tone? {
        // Budget left: the more is left, the better.
        if containsAny(line, ["осталось", "остаток", "left", "remaining", "queda"]) {
            return percent <= 10 ? .bad : percent <= 25 ? .warning : .good
        }
        // Budget used: «потрачено X из Y (Z%)».
        if containsAny(line, [" из ", " of ", " de "]) && containsAny(line, ["бюджет", "лимит", "предел", "превыш", "риск", "budget", "limit", "presupuesto"]) {
            return percent >= 100 ? .bad : percent >= 80 ? .warning : .good
        }
        // Goal progress: always a step forward.
        if containsAny(line, ["цел", "прогресс", "goal", "progress", "meta", "objetivo"]) && !negative {
            return .good
        }
        // Savings rate: positive is good, negative is bad.
        if containsAny(line, ["норма сбережений", "savings rate", "tasa de ahorro"]) {
            return negative ? .bad : (percent > 0 ? .good : .neutral)
        }
        // A share of a whole: neutral information.
        if containsAny(line, ["от всех", "всех расходов", "занимает", "доля", "of all", "share", "del total"]) {
            return .neutral
        }
        return nil
    }

    private static func changeTone(line: String, isUp: Bool) -> Tone {
        if containsAny(line, moreIsGood) { return isUp ? .good : .bad }
        if containsAny(line, moreIsBad) { return isUp ? .bad : .good }
        return .neutral
    }

    private static func containsAny(_ line: String, _ words: [String]) -> Bool {
        words.contains { line.contains($0) }
    }
}

/// The date under a chat in «История»: time today, «Вчера», a day and month
/// this year, with the year otherwise. Never the raw ISO string.
enum AssistantHistoryDate {
    static func label(_ raw: String?, now: Date = Date(), calendar: Calendar = AppDateFormatters.localCalendar) -> String? {
        guard let raw, let date = AppDateFormatters.parseTimestamp(raw) else { return nil }
        if calendar.isDate(date, inSameDayAs: now) {
            return AppDateFormatters.shortTime.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "date.yesterday")
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return AppDateFormatters.dayMonth.string(from: date)
        }
        return AppDateFormatters.dayMonthYear.string(from: date)
    }
}

/// The text «Скопировать» puts on the pasteboard: the answer without its
/// markdown markers (headings, bold, list dashes stay readable as text).
enum AssistantCopyText {
    static func plain(_ markdown: String) -> String {
        markdown
            .components(separatedBy: "\n")
            .map { line -> String in
                var line = line
                // «## Заголовок» → «Заголовок».
                if let heading = line.firstMatch(of: /^\s{0,3}#{1,6}\s+/) {
                    line.removeSubrange(heading.range)
                }
                // «* пункт» / «- пункт» → «• пункт».
                if let bullet = line.firstMatch(of: /^(\s*)[*\-+]\s+/) {
                    line.replaceSubrange(bullet.range, with: String(bullet.output.1) + "• ")
                }
                return inlinePlain(line)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Bold, italic, code and links without their markers.
    private static func inlinePlain(_ line: String) -> String {
        guard let attributed = try? AttributedString(
            markdown: line,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return line }
        return String(attributed.characters)
    }
}
