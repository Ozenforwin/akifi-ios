import Foundation

/// A ranked category for a new entry.
struct QuickEntryCategorySuggestion: Equatable, Sendable, Identifiable {
    enum Reason: String, Equatable, Sendable {
        /// The same description / merchant was filed under it before —
        /// the most recent such row comes first.
        case sameText
        /// A word of the phrase is the category's name.
        case categoryName
        /// This exact amount, in this currency, was filed under it — «81000»
        /// alone is the coffee entered that way again and again.
        case sameAmount
        /// A similar description was filed under it.
        case similarText
        /// Used often, recently, at this time of day / day of week.
        case frequent
    }

    let categoryId: String
    /// 0…1. ≥ `QuickEntryPredictor.autoApplyThreshold` is applied without
    /// asking; below it the UI offers it as a chip.
    let confidence: Double
    let reason: Reason

    var id: String { categoryId }
}

/// One-tap repeat of an entry the user keeps making («Кофе · 81 000 ₫ ·
/// Семейный»), or of a recent one when there are not enough of those.
struct QuickEntryRepeatItem: Equatable, Sendable, Identifiable {
    /// Stable identity of the pattern (type, account, category, amount,
    /// currency).
    let id: String
    /// The newest row of the pattern.
    let sourceTransactionId: String
    let type: TransactionType
    /// The pattern's description when its rows agree on one, else empty
    /// (the category names it).
    let description: String
    let categoryId: String?
    let accountId: String
    /// What the user entered: the foreign amount when the row was typed in
    /// another currency, otherwise the account amount. Main units.
    let amount: Decimal
    /// Entry currency of `amount` (ISO, uppercase).
    let currencyCode: String
    /// ADR-001: the stored amount, kopecks in `accountCurrency`.
    let amountNative: Int64
    let accountCurrency: String
    let lastUsed: Date?
    /// How many history rows share this pattern.
    let useCount: Int

    var isForeign: Bool { currencyCode.uppercased() != accountCurrency.uppercased() }

    /// Overrides that recreate this entry in the engine — the date is now,
    /// a foreign amount is converted again at today's rate on save. An
    /// amount in the account's own currency follows the account if the user
    /// switches it (like the form); a foreign one keeps its currency.
    var overrides: QuickEntryOverrides {
        QuickEntryOverrides(
            type: type,
            amount: amount,
            currencyDefault: isForeign ? .code(currencyCode.uppercased()) : .account,
            accountId: accountId,
            category: categoryId.map { .category($0) } ?? .none,
            description: description
        )
    }
}

/// Category and currency prediction and «Повторить» from the user's
/// history. Pure: same context, text and clock → same answer.
///
/// Category ranking, per type (expense and income never mix):
/// 1. same text — the category of the user's most recent row with this
///    exact description or merchant (a partner's row on a shared account
///    when the user has none);
/// 2. category name — a word of the phrase names a category. It goes
///    first when only a partner's rows carry the same text: «кофе» filed
///    under «Продукты» by a partner must not beat the user's own «Кофе»
///    category (device feedback 2026-11-28). The user's own history still
///    wins over a name — that is how a correction is learned;
/// 3. same amount — the categories this exact amount in this currency was
///    filed under. Applied by itself only when nothing but the amount was
///    typed and the amount keeps going to one category («81000» → Кофе);
///    with words it only orders the chips;
/// 4. similar text — fuzzy word overlap with past descriptions;
/// 5. frequency — recency-weighted use, boosted at a similar time of day
///    and day of week.
/// Hidden categories are never returned; partner duplicates on shared
/// accounts count for their display twin (`QuickEntryContext`).
enum QuickEntryPredictor {

    /// Suggestions at or above this are applied automatically.
    static let autoApplyThreshold = 0.55
    /// Half-life of a history row's weight.
    static let recencyHalfLifeDays = 45.0
    /// A typed amount picks its category by itself once it went there at
    /// least this many times, making up at least this share of its uses.
    static let sameAmountMinUses = 2
    static let sameAmountMinShare = 0.6

    static func rankCategories(
        text: String,
        type: TransactionType,
        accountId: String? = nil,
        amount: Decimal? = nil,
        currencyCode: String? = nil,
        entryDate: Date,
        nameHints: [QuickEntryParse.CategoryHint] = [],
        context: QuickEntryContext,
        now: Date = Date(),
        limit: Int = 5
    ) -> [QuickEntryCategorySuggestion] {
        guard type != .transfer, limit > 0 else { return [] }
        let candidates = context.displayCategories(for: type)
        let valid = Set(candidates.map(\.id))
        guard !valid.isEmpty else { return [] }

        let items = context.history.filter { $0.type == type }
        let calendar = context.calendar
        let today = calendar.startOfDay(for: now)
        func weight(_ item: QuickEntryHistoryItem) -> Double {
            var w = 1.0
            if let day = item.day {
                let age = max(0, calendar.dateComponents([.day], from: day, to: today).day ?? 0)
                w = pow(0.5, Double(age) / recencyHalfLifeDays)
            } else {
                w = 0.1
            }
            if !item.isOwn { w *= 0.5 }
            if let accountId, item.accountId == accountId { w *= 1.25 }
            return w
        }

        var result: [QuickEntryCategorySuggestion] = []
        var taken: Set<String> = []
        func add(_ id: String, _ confidence: Double, _ reason: QuickEntryCategorySuggestion.Reason) {
            guard valid.contains(id), !taken.contains(id) else { return }
            taken.insert(id)
            result.append(QuickEntryCategorySuggestion(categoryId: id, confidence: min(1, max(0, confidence)), reason: reason))
        }

        let identity = QuickEntryText.identityKey(text)
        let keys = QuickEntryText.matchKeys(text)

        // 2 (computed first). Categories the phrase names, strongest first.
        var named: [(id: String, confidence: Double)] = []
        for hint in nameHints where hint.type.rawValue == type.rawValue {
            guard let id = context.displayCategoryIdById[hint.categoryId], valid.contains(id),
                  !named.contains(where: { $0.id == id }) else { continue }
            named.append((id, 0.6 + 0.25 * hint.confidence))
        }

        // 1. Same text: the user's most recent row, else a partner's.
        var sameText: [(id: String, confidence: Double)] = []
        var sameTextIsOwn = false
        if !identity.isEmpty {
            let same = items.filter {
                ($0.identity == identity || $0.merchantIdentity == identity) && $0.categoryId.map(valid.contains) == true
            }
            let latestOwn = same.first(where: \.isOwn)
            sameTextIsOwn = latestOwn != nil
            if let latest = latestOwn ?? same.first, let latestCategory = latest.categoryId {
                var byCategory: [String: Double] = [:]
                for item in same { byCategory[item.categoryId!, default: 0] += weight(item) }
                let total = byCategory.values.reduce(0, +)
                let share = total > 0 ? (byCategory[latestCategory] ?? 0) / total : 1
                let top = 0.7 + 0.25 * share
                sameText.append((latestCategory, top))
                for (id, w) in byCategory.sorted(by: { $0.value > $1.value }) where id != latestCategory {
                    sameText.append((id, min(top - 0.01, 0.35 + 0.3 * (total > 0 ? w / total : 0))))
                }
            }
        }

        // A named category goes first unless the user's own rows with this
        // text say otherwise (a partner's filing never overrules the name).
        let nameFirst: Bool = {
            guard let topNamed = named.first else { return false }
            guard let topSame = sameText.first else { return true }
            return topSame.id != topNamed.id && !sameTextIsOwn
        }()
        if nameFirst, let topNamed = named.first {
            for item in named { add(item.id, item.confidence, .categoryName) }
            for item in sameText { add(item.id, min(item.confidence, topNamed.confidence - 0.01), .sameText) }
        } else {
            for item in sameText { add(item.id, item.confidence, .sameText) }
            for item in named { add(item.id, item.confidence, .categoryName) }
        }

        // 3. Same amount in the same currency.
        if let amount, amount > 0, let currency = currencyCode?.uppercased() {
            var mass: [String: Double] = [:]
            var count: [String: Int] = [:]
            for item in items where item.entryAmount == amount && item.entryCurrency == currency {
                guard let cat = item.categoryId, valid.contains(cat) else { continue }
                mass[cat, default: 0] += weight(item)
                count[cat, default: 0] += 1
            }
            let total = mass.values.reduce(0, +)
            let ranked = mass.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            // Only the amount was typed: a pattern that keeps going to one
            // category is applied. With words, the words decide.
            let amountOnly = identity.isEmpty
            for (index, entry) in ranked.enumerated() {
                let share = total > 0 ? entry.value / total : 0
                var confidence: Double
                if index == 0, (count[entry.key] ?? 0) >= sameAmountMinUses, share >= sameAmountMinShare {
                    confidence = 0.6 + 0.3 * share
                } else {
                    confidence = 0.3 + 0.2 * share
                }
                if !amountOnly { confidence = min(confidence, autoApplyThreshold - 0.05) }
                add(entry.key, confidence, .sameAmount)
            }
        }

        // 4. Similar text.
        if !keys.isEmpty {
            var best: [String: Double] = [:]
            var mass: [String: Double] = [:]
            for item in items {
                guard let cat = item.categoryId, valid.contains(cat), !item.keys.isEmpty else { continue }
                let sim = QuickEntryText.overlap(keys, item.keys)
                guard sim >= 0.3 else { continue }
                best[cat] = max(best[cat] ?? 0, sim)
                mass[cat, default: 0] += sim * weight(item)
            }
            let totalMass = mass.values.reduce(0, +)
            let ranked = best.keys.sorted { a, b in
                let sa = (best[a] ?? 0) * (0.7 + 0.3 * (mass[a] ?? 0) / max(totalMass, 0.0001))
                let sb = (best[b] ?? 0) * (0.7 + 0.3 * (mass[b] ?? 0) / max(totalMass, 0.0001))
                return sa != sb ? sa > sb : a < b
            }
            for id in ranked {
                let share = (mass[id] ?? 0) / max(totalMass, 0.0001)
                add(id, 0.3 + 0.4 * (best[id] ?? 0) * (0.7 + 0.3 * share), .similarText)
            }
        }

        // 5. Frequency, weighted by recency and the moment of the entry.
        let entryHour = calendar.component(.hour, from: entryDate)
        let entryWeekday = calendar.component(.weekday, from: entryDate)
        var frequency: [String: Double] = [:]
        for item in items {
            guard let cat = item.categoryId, valid.contains(cat) else { continue }
            var w = weight(item)
            if let hour = item.hour {
                let diff = abs(hour - entryHour)
                let circular = min(diff, 24 - diff)
                w *= circular <= 1 ? 1.6 : (circular <= 3 ? 1.25 : 1)
            }
            if let day = item.day {
                let weekday = calendar.component(.weekday, from: day)
                if weekday == entryWeekday {
                    w *= 1.3
                } else if isWeekend(weekday) == isWeekend(entryWeekday) {
                    w *= 1.1
                }
            }
            frequency[cat, default: 0] += w
        }
        let totalFrequency = frequency.values.reduce(0, +)
        for (id, w) in frequency.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }) {
            add(id, 0.1 + 0.35 * (totalFrequency > 0 ? w / totalFrequency : 0), .frequent)
        }

        return Array(result.prefix(limit))
    }

    /// The type the same text was always entered with, if it was ever
    /// entered and always the same way («зарплата» → income).
    static func historyType(for text: String, context: QuickEntryContext) -> TransactionType? {
        let identity = QuickEntryText.identityKey(text)
        guard !identity.isEmpty else { return nil }
        let types = Set(context.history.filter {
            $0.identity == identity || $0.merchantIdentity == identity
        }.map(\.type))
        return types.count == 1 ? types.first : nil
    }

    private static func isWeekend(_ weekday: Int) -> Bool {
        weekday == 1 || weekday == 7
    }

    // MARK: - Entry currency

    /// Rows of the account the currency vote looks at: the newest this many…
    static let currencyWindowRows = 12
    /// …entered within this many days.
    static let currencyWindowDays = 30
    /// Each older row counts this much less than the one after it.
    static let currencyRowDecay = 0.7
    /// The account's own currency always takes part with this weight.
    static let accountCurrencyBase = 0.2
    /// An amount more than this many times below the smallest (or above the
    /// largest) ever entered in a currency is not typical for it.
    static let typicalAmountFactor: Decimal = 5

    /// The currencies entered on `account` lately, each with its vote:
    /// the account's newest rows (all members' — on a shared account the
    /// family travels together; not the subscription charges the server
    /// posts) within `currencyWindowDays`, the newest counting most. The
    /// account's own currency always takes part.
    static func recentCurrencies(on account: Account, context: QuickEntryContext, now: Date = Date()) -> [String: Double] {
        let calendar = context.calendar
        let today = calendar.startOfDay(for: now)
        var votes: [String: Double] = [account.currency.uppercased(): accountCurrencyBase]
        var index = 0
        for item in context.history where item.accountId == account.id && !item.isAutoPosted {
            if index >= currencyWindowRows { break }
            guard let currency = item.entryCurrency, let day = item.day else { continue }
            let age = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            if age > currencyWindowDays { break }   // history is newest first
            votes[currency, default: 0] += pow(currencyRowDecay, Double(index))
            index += 1
        }
        return votes
    }

    /// The currency an amount on `account` is in when nothing names one.
    ///
    /// The vote of `recentCurrencies`; rows with this very amount add a
    /// bounded bonus to a currency already in it. A currency the amount is
    /// not typical for (`typicalAmountFactor`) almost drops out: abroad
    /// «81000» is dong on a rouble account, while «300» is still roubles.
    static func entryCurrency(
        on account: Account?,
        amount: Decimal?,
        type: TransactionType,
        context: QuickEntryContext,
        now: Date = Date()
    ) -> (code: String, fromHistory: Bool) {
        guard let account else { return (context.fallbackCurrency, false) }
        let own = account.currency.uppercased()
        let calendar = context.calendar
        let today = calendar.startOfDay(for: now)

        var votes = recentCurrencies(on: account, context: context, now: now)

        if let amount, amount > 0 {
            var bonus: [String: Double] = [:]
            for item in context.history
            where item.accountId == account.id && item.type == type && item.entryAmount == amount && !item.isAutoPosted {
                guard let currency = item.entryCurrency else { continue }
                var w = item.day.map { day in
                    pow(0.5, Double(max(0, calendar.dateComponents([.day], from: day, to: today).day ?? 0)) / recencyHalfLifeDays)
                } ?? 0.1
                if !item.isOwn { w *= 0.5 }
                bonus[currency, default: 0] += w
            }
            // A tie-breaker among the currencies in play, never a revival:
            // home again, an amount once typed in dong stays roubles.
            for (currency, b) in bonus where votes[currency] != nil { votes[currency, default: 0] += min(1, b) }
            for currency in Array(votes.keys) where !isTypical(amount, for: currency, context: context) {
                votes[currency, default: 0] *= 0.01
            }
        }

        let winner = votes.max { a, b in
            if a.value != b.value { return a.value < b.value }
            // Ties: the account's own, then alphabetical.
            if (a.key == own) != (b.key == own) { return a.key != own }
            return a.key > b.key
        }?.key ?? own
        return (winner, winner != own)
    }

    /// `amount` lies within `typicalAmountFactor` of what was ever entered
    /// in `currency`; a currency never entered has no evidence against it.
    static func isTypical(_ amount: Decimal, for currency: String, context: QuickEntryContext) -> Bool {
        guard let range = context.entryAmountRanges[currency.uppercased()] else { return true }
        return amount * typicalAmountFactor >= range.lowerBound && amount <= range.upperBound * typicalAmountFactor
    }

    // MARK: - Repeat («Повторить»)

    /// Half-life of a row's weight in the «Повторить» ranking.
    static let repeatHalfLifeDays = 30.0
    /// A pattern is offered first when it was entered at least this many
    /// times, the last time within `repeatRecentDays`.
    static let repeatMinUses = 2
    static let repeatRecentDays = 60
    /// Half-life when the typed amount picks the patterns: a monthly payment
    /// (alimony, rent) keeps its weight between two payments.
    static let amountRepeatHalfLifeDays = 180.0

    /// Entries worth one tap, best first.
    ///
    /// A pattern is the same type, account, category, amount and currency —
    /// the description doesn't split it («Кофе» and an undescribed row at
    /// 81 000 ₫ in «Кофе» are one habit). Patterns entered at least
    /// `repeatMinUses` times, recently, and in a currency still entered on
    /// their account (a trip's rupees stop being a habit once the family
    /// enters dong — `recentCurrencies`) come first, ranked by recency-
    /// weighted use (a partner's rows on a shared account count half;
    /// rows from around this time of day count more — coffee in the
    /// morning, dinner at night). Free slots are filled with the user's own
    /// other entries, newest first. A partner's one-off is never offered,
    /// nor a subscription charge the server posts by itself.
    /// Rows on deleted accounts, rows with neither a description nor a
    /// category and zero amounts are skipped; a hidden category is dropped.
    ///
    /// `amount` (the field holds just a number — «15000»): only patterns
    /// entered with exactly that amount, in `currencyCode` when the phrase
    /// named one, else in a currency still entered on their account. Any
    /// pattern used `repeatMinUses` times counts as a habit however long ago
    /// (a monthly payment is never «recent»), weighted over
    /// `amountRepeatHalfLifeDays`; the user's one-offs follow, newest first.
    /// Vladimir, 2026-11-28: «ввожу 15000 — он не подсказывает, что это
    /// повторить алименты».
    ///
    /// `words` (the field holds words and no amount — «Алименты»): only
    /// patterns whose description or merchant has every typed word (match
    /// keys; a typed word may be the start of one — «алим»), ranked like
    /// the amount's: the amount comes with the tap. Vladimir, 2026-12-08:
    /// «напишу алименты — категорию предложит, а сумму нет».
    static func repeatCandidates(
        context: QuickEntryContext,
        type: TransactionType? = nil,
        limit: Int = 6,
        now: Date = Date(),
        amount: Decimal? = nil,
        currencyCode: String? = nil,
        words: [String]? = nil
    ) -> [QuickEntryRepeatItem] {
        guard limit > 0 else { return [] }
        let typedCurrency = amount == nil ? nil : currencyCode?.uppercased()
        let words = words.flatMap { $0.isEmpty ? nil : $0 }
        let picked = amount != nil || words != nil
        let halfLife = picked ? amountRepeatHalfLifeDays : repeatHalfLifeDays

        struct Pattern {
            var rows: [QuickEntryHistoryItem] = []   // newest first
            var score = 0.0
            var hasOwn = false
        }

        let calendar = context.calendar
        let today = calendar.startOfDay(for: now)
        let nowHour = calendar.component(.hour, from: now)
        func age(_ item: QuickEntryHistoryItem) -> Int? {
            item.day.map { max(0, calendar.dateComponents([.day], from: $0, to: today).day ?? 0) }
        }
        func weight(_ item: QuickEntryHistoryItem) -> Double {
            var w = age(item).map { pow(0.5, Double($0) / halfLife) } ?? 0.05
            if !item.isOwn { w *= 0.5 }
            if let hour = item.hour {
                let diff = abs(hour - nowHour)
                let circular = min(diff, 24 - diff)
                w *= circular <= 1 ? 1.5 : (circular <= 3 ? 1.2 : 1)
            }
            return w
        }

        var order: [String] = []
        var patterns: [String: Pattern] = [:]
        for item in context.history where !item.isAutoPosted {
            if let type, item.type != type { continue }
            guard let accountId = item.accountId, context.account(accountId) != nil,
                  let currency = item.entryCurrency, item.entryAmount > 0 else { continue }
            guard !item.text.isEmpty || item.categoryId != nil else { continue }
            if let amount, item.entryAmount != amount { continue }
            if let typedCurrency, currency != typedCurrency { continue }
            if let words, !hasEvery(words, in: item.keys) { continue }
            let key = [item.type.rawValue, accountId, item.categoryId ?? "-", "\(item.entryAmount)", currency]
                .joined(separator: "|")
            if patterns[key] == nil {
                order.append(key)
                patterns[key] = Pattern()
            }
            patterns[key]!.rows.append(item)
            patterns[key]!.score += weight(item)
            if item.isOwn { patterns[key]!.hasOwn = true }
        }

        var inPlay: [String: Set<String>] = [:]
        func isInPlay(_ currency: String, on accountId: String) -> Bool {
            if let known = inPlay[accountId] { return known.contains(currency) }
            let currencies = context.account(accountId).map { Set(recentCurrencies(on: $0, context: context, now: now).keys) } ?? []
            inPlay[accountId] = currencies
            return currencies.contains(currency)
        }

        var habits: [(key: String, score: Double)] = []
        var others: [String] = []
        for key in order {
            guard let pattern = patterns[key], let newest = pattern.rows.first,
                  let accountId = newest.accountId, let currency = newest.entryCurrency else { continue }
            // The typed currency settles it; otherwise one the account
            // still uses (a trip's 15 000 rupees aren't offered at home).
            let currencyFits = typedCurrency != nil || isInPlay(currency, on: accountId)
            if picked {
                guard currencyFits else { continue }
                if pattern.rows.count >= repeatMinUses {
                    habits.append((key, pattern.score))
                } else if pattern.hasOwn {
                    others.append(key)
                }
                continue
            }
            let recent = age(newest).map { $0 <= repeatRecentDays } ?? false
            if pattern.rows.count >= repeatMinUses, recent, currencyFits {
                habits.append((key, pattern.score))
            } else if pattern.hasOwn {
                others.append(key)   // `order` is newest first
            }
        }
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        habits.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return (position[a.key] ?? 0) < (position[b.key] ?? 0)   // newer first
        }

        let keys = habits.map(\.key) + others
        return keys.prefix(limit).compactMap { key in
            guard let pattern = patterns[key], let newest = pattern.rows.first,
                  let accountId = newest.accountId, let account = context.account(accountId),
                  let currency = newest.entryCurrency else { return nil }
            return QuickEntryRepeatItem(
                id: key,
                sourceTransactionId: newest.transactionId,
                type: newest.type,
                description: repeatDescription(pattern.rows),
                categoryId: newest.categoryId,
                accountId: accountId,
                amount: newest.entryAmount,
                currencyCode: currency,
                amountNative: abs(newest.amountNative),
                accountCurrency: account.currency.uppercased(),
                lastUsed: newest.day,
                useCount: pattern.rows.count
            )
        }
    }

    /// Every typed word is in the row's words: equal, or the start of one
    /// (`QuickEntryText.similarity` ≥ 0.9 — «алим» / «алименты»).
    static func hasEvery(_ typed: [String], in keys: [String]) -> Bool {
        typed.allSatisfy { word in keys.contains { QuickEntryText.similarity(word, $0) >= 0.9 } }
    }

    /// The description a pattern repeats with: the one its described rows
    /// agree on (newest wording, own rows first), else the one most of them
    /// share; empty when they disagree — the category names the item then,
    /// and «Пицца» isn't saved again for a «Ресторан · 200 000 ₫» habit.
    static func repeatDescription(_ rows: [QuickEntryHistoryItem]) -> String {
        let described = rows.filter { !$0.text.isEmpty && !$0.identity.isEmpty }
        guard !described.isEmpty else {
            // Text without meaningful words («!!!») — repeat it as it was.
            return rows.first(where: { !$0.text.isEmpty })?.text ?? ""
        }
        var counts: [String: Int] = [:]
        for row in described { counts[row.identity, default: 0] += 1 }
        let top = counts.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }!
        let agreed = counts.count == 1
            || (top.value >= 2 && Double(top.value) / Double(described.count) >= 0.6)
        guard agreed else { return "" }
        let matching = described.filter { $0.identity == top.key }
        return (matching.first(where: \.isOwn) ?? matching.first)?.text ?? ""
    }
}
