import Foundation
import Observation

// «Новые оплаты» (1.6.1, Vladimir: «Делай»): Apple Pay payments that a
// Shortcuts automation hands over — «Транзакция» → «Записать оплату»
// (`RecordPaymentIntent`). They wait here, on this device only, until the
// user files them: «Записать» books the prepared draft through the same
// path as quick entry; «Изменить» opens the full form. Third-party apps
// can't read Wallet themselves (FinanceKit is US-only, Apple Card / Cash),
// so the automation is the only way in.

/// One payment waiting to be filed.
struct PendingPayment: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    /// Main units, positive.
    let amount: Decimal
    /// ISO code read from the amount («$5.00» → USD); nil when the text
    /// named none — the account's currency is assumed then.
    let currencyCode: String?
    /// «Продавец» of the transaction.
    let merchant: String?
    /// The Wallet card's name.
    let card: String?
    let date: Date
    /// The amount as Shortcuts passed it, for the record.
    let rawAmount: String

    init(id: UUID = UUID(), amount: Decimal, currencyCode: String?, merchant: String?, card: String?, date: Date, rawAmount: String) {
        self.id = id
        self.amount = amount
        self.currencyCode = currencyCode
        self.merchant = merchant
        self.card = card
        self.date = date
        self.rawAmount = rawAmount
    }

    /// Merchant / card text as typed by Wallet: trimmed, nil when empty.
    static func clean(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : String(trimmed.prefix(120))
    }
}

// MARK: - Amount text

/// Reads the amount Shortcuts passes as text — formatted for the phone's
/// region and the card's currency: «$5.00», «5,00 €», «1 250,00 ₽»,
/// «₫81,000», «LKR 15,000.00», «€1.234,56». Pure, unit-tested.
enum PaymentAmountParser {
    /// Symbols that name one currency (longest first). «$» is read as US
    /// dollars; «¥» as yen. Anything else is left to the account.
    static let symbols: [(String, String)] = [
        ("US$", "USD"), ("A$", "AUD"), ("C$", "CAD"), ("HK$", "HKD"), ("S$", "SGD"), ("NZ$", "NZD"), ("R$", "BRL"),
        ("руб.", "RUB"), ("руб", "RUB"), ("р.", "RUB"),
        ("$", "USD"), ("€", "EUR"), ("£", "GBP"), ("₽", "RUB"), ("₸", "KZT"), ("₫", "VND"), ("₹", "INR"),
        ("₺", "TRY"), ("₴", "UAH"), ("₾", "GEL"), ("₩", "KRW"), ("฿", "THB"), ("¥", "JPY"), ("₱", "PHP"),
        ("zł", "PLN"), ("Kč", "CZK"), ("Rp", "IDR"), ("RM", "MYR"),
    ]

    static func parse(_ raw: String, isKnownCode: (String) -> Bool = { Currency(code: $0) != nil }) -> (amount: Decimal, currency: String?)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Currency: a 3-letter ISO code first, then a symbol.
        var currency: String?
        let letters = text.uppercased().split { !$0.isLetter }
        for word in letters where word.count == 3 && word.allSatisfy({ $0.isASCII }) {
            if isKnownCode(String(word)) { currency = String(word); break }
        }
        if currency == nil {
            for (symbol, code) in symbols where text.localizedCaseInsensitiveContains(symbol) {
                currency = code
                break
            }
        }

        // The number: from the first digit to the last, separators kept.
        let chars = Array(text)
        guard let first = chars.firstIndex(where: \.isNumber),
              let last = chars.lastIndex(where: \.isNumber) else { return nil }
        let spaces: Set<Character> = [" ", "\u{00A0}", "\u{202F}", "\u{2009}", "'", "’"]
        var body = String(chars[first...last].filter { !spaces.contains($0) })
        guard body.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) else { return nil }

        let dots = body.filter { $0 == "." }.count
        let commas = body.filter { $0 == "," }.count
        if dots > 0 && commas > 0 {
            // Both: the later one is the decimal separator.
            let decimal: Character = body.lastIndex(of: ".")! > body.lastIndex(of: ",")! ? "." : ","
            let group: Character = decimal == "." ? "," : "."
            body.removeAll { $0 == group }
            body = body.replacingOccurrences(of: String(decimal), with: ".")
        } else if dots + commas > 0 {
            let separator: Character = dots > 0 ? "." : ","
            let count = max(dots, commas)
            let tail = body.split(separator: separator, omittingEmptySubsequences: false).last ?? ""
            if count > 1 || tail.count == 3 {
                // «1,250,000», «81,000», «1.500» — grouping.
                body.removeAll { $0 == separator }
            } else {
                body = body.replacingOccurrences(of: String(separator), with: ".")
            }
        }
        guard let amount = Decimal(string: body, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else { return nil }
        return (amount, currency)
    }
}

// MARK: - Store

/// The waiting payments, newest first, in a file of this device (not
/// synced: the automation is set up per device, and a payment is filed
/// once). Cleared on sign-out.
@Observable @MainActor
final class PendingPaymentsStore {
    static let shared = PendingPaymentsStore()

    private(set) var items: [PendingPayment] = []
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL = PendingPaymentsStore.defaultURL) {
        self.fileURL = fileURL
        reload()
    }

    nonisolated static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PendingPayments", isDirectory: true).appendingPathComponent("payments.json")
    }

    var count: Int { items.count }

    func reload() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([PendingPayment].self, from: data) else {
            items = []
            return
        }
        items = decoded.sorted { $0.date > $1.date }
    }

    func add(_ payment: PendingPayment) {
        items.removeAll { $0.id == payment.id }
        items.insert(payment, at: 0)
        items.sort { $0.date > $1.date }
        persist()
    }

    func remove(_ id: PendingPayment.ID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func removeAll() {
        items = []
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            // Readable after the first unlock — the automation runs right
            // after a payment, often with the phone locked.
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLogger.data.error("Pending payments not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Filing

/// Which account a Wallet card books to: what the user chose last time
/// for that card, else an account whose name the card's name contains.
/// And «Оплачено с» (device feedback 2026-11-29): the family card's
/// payments go on the shared «Семейный», paid from the own «IBT BANK» —
/// filed that way once, the next «Записать» repeats the auto-transfer.
/// Whatever the user files last for the card wins, a plain expense too (so
/// a source dropped in the form never comes back by itself).
enum CardAccountMemory {
    static let key = "applePay.cardAccounts"
    /// Card → `["account": target id, "source": «Оплачено с» id]`.
    static let sourceKey = "applePay.cardPaymentSources"

    static func remember(card: String?, accountId: String?, paymentSourceId: String? = nil, defaults: UserDefaults = .standard) {
        guard let card = PendingPayment.clean(card)?.lowercased(), let accountId else { return }
        var map = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        map[card] = accountId
        defaults.set(map, forKey: key)

        var sources = defaults.dictionary(forKey: sourceKey) as? [String: [String: String]] ?? [:]
        if let paymentSourceId, paymentSourceId != accountId {
            sources[card] = ["account": accountId, "source": paymentSourceId]
        } else {
            sources[card] = nil
        }
        defaults.set(sources, forKey: sourceKey)
    }

    /// «Оплачено с» for a payment of `card` booked to `accountId`: the own
    /// account the user paid that card's payments from last time — only for
    /// the same target, a shared one (where the form offers the choice), and
    /// while the source is still an own money account.
    static func paymentSourceId(
        for card: String?,
        accountId: String?,
        context: QuickEntryContext,
        sharedAccountIds: Set<String>,
        defaults: UserDefaults = .standard
    ) -> String? {
        guard let card = PendingPayment.clean(card)?.lowercased(), let accountId,
              let entry = (defaults.dictionary(forKey: sourceKey) as? [String: [String: String]])?[card],
              entry["account"] == accountId,
              let sourceId = entry["source"], sourceId != accountId,
              sharedAccountIds.contains(accountId),
              let source = context.account(sourceId),
              source.isMoneyAccount,
              let me = context.currentUserId, source.userId == me
        else { return nil }
        return sourceId
    }

    /// Operations filed from the inbox and their card, newest last — so a
    /// later move of one to another account teaches the card too.
    static let filedKey = "applePay.filedTransactions"
    static let filedLimit = 300

    /// A payment of `card` was filed as `transactionId`.
    static func noteFiled(transactionId: String, card: String?, defaults: UserDefaults = .standard) {
        guard let card = PendingPayment.clean(card)?.lowercased() else { return }
        let id = transactionId.lowercased()
        var filed = (defaults.array(forKey: filedKey) as? [[String]] ?? []).filter { $0.first != id }
        filed.append([id, card])
        defaults.set(Array(filed.suffix(filedLimit)), forKey: filedKey)
    }

    /// The card an inbox-filed operation was paid with; nil for any other.
    static func filedCard(transactionId: String, defaults: UserDefaults = .standard) -> String? {
        let id = transactionId.lowercased()
        return (defaults.array(forKey: filedKey) as? [[String]])?.last { $0.first == id }?.last
    }

    /// The user moved an operation to another account (or «Оплачено с»)
    /// after filing it — the account was wrong and was fixed in the
    /// operation, while the card kept booking to the wrong one (device
    /// feedback 2026-12-08). If it came from the inbox, its card books there
    /// from now on.
    static func corrected(transactionId: String, accountId: String?, paymentSourceId: String?, defaults: UserDefaults = .standard) {
        guard let card = filedCard(transactionId: transactionId, defaults: defaults) else { return }
        remember(card: card, accountId: accountId, paymentSourceId: paymentSourceId, defaults: defaults)
    }

    static func accountId(for card: String?, context: QuickEntryContext, defaults: UserDefaults = .standard) -> String? {
        guard let card = PendingPayment.clean(card) else { return nil }
        let map = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        if let id = map[card.lowercased()], context.account(id) != nil { return id }
        let words = QuickEntryText.words(card).map { $0.lowercased() }
        return context.accounts.first { account in
            let name = QuickEntryText.words(account.name).map { $0.lowercased() }
            return !name.isEmpty && name.allSatisfy { words.contains($0) }
        }?.id
    }
}

enum PendingPaymentPlanner {
    /// Where a prepared payment's category came from — what the inbox may
    /// claim about it.
    enum CategoryOrigin: Equatable, Sendable {
        /// The user's own entries (this merchant before, or a category the
        /// merchant's name names).
        case records
        /// The kind of place the merchant is (`MerchantCategoryGuess`).
        case merchantKind
        /// Nothing fits: the user picks one.
        case none
        /// The user picked it in the inbox.
        case chosen
    }

    /// What the user changed in the inbox row before filing it: a category
    /// (a pick only fills the row — «Записать» files it; it used to file at
    /// once, on whatever account was guessed — device feedback 2026-12-08)
    /// and the account.
    struct Choice: Equatable, Sendable {
        var categoryId: String?
        var accountId: String?

        init(categoryId: String? = nil, accountId: String? = nil) {
            self.categoryId = categoryId
            self.accountId = accountId
        }
    }

    struct Plan {
        let draft: QuickEntryDraft
        let categoryOrigin: CategoryOrigin
        /// «Оплачено с» remembered for the card (`CardAccountMemory`).
        var paymentSourceId: String?
    }

    /// The transaction a payment becomes: an expense of its amount in its
    /// currency on the card's account (or the usual default), dated when
    /// it was paid, described by the merchant, filed where that merchant
    /// and amount usually go — or, for a merchant never filed before, where
    /// its kind of place goes («… Mart» → «Продукты»).
    /// `sharedAccountIds` — accounts shared with someone (where «Оплачено
    /// с» applies; `AccountSharingIndex`).
    static func plan(
        for payment: PendingPayment,
        context: QuickEntryContext,
        sharedAccountIds: Set<String> = [],
        choice: Choice = Choice(),
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> Plan {
        // An account picked in the row, while it still exists.
        let accountId = choice.accountId.flatMap { context.account($0)?.id }
        var plan: Plan
        if let picked = choice.categoryId, context.displayCategory(picked) != nil {
            plan = Plan(
                draft: draft(for: payment, context: context, category: .category(picked), accountId: accountId, defaults: defaults, now: now),
                categoryOrigin: .chosen
            )
        } else {
            plan = categorized(payment, context: context, accountId: accountId, defaults: defaults, now: now)
        }
        if plan.draft.type == .expense {
            plan.paymentSourceId = CardAccountMemory.paymentSourceId(
                for: payment.card, accountId: plan.draft.accountId, context: context,
                sharedAccountIds: sharedAccountIds, defaults: defaults
            )
        }
        return plan
    }

    private static func categorized(_ payment: PendingPayment, context: QuickEntryContext, accountId: String?, defaults: UserDefaults, now: Date) -> Plan {
        let automatic = draft(for: payment, context: context, category: .automatic, accountId: accountId, defaults: defaults, now: now)
        if automatic.categoryId != nil { return Plan(draft: automatic, categoryOrigin: .records) }
        guard let guessed = MerchantCategoryGuess.categoryId(merchant: payment.merchant, categories: context.displayCategories(for: .expense)) else {
            return Plan(draft: automatic, categoryOrigin: .none)
        }
        return Plan(
            draft: draft(for: payment, context: context, category: .category(guessed), accountId: accountId, defaults: defaults, now: now),
            categoryOrigin: .merchantKind
        )
    }

    static func draft(for payment: PendingPayment, context: QuickEntryContext, defaults: UserDefaults = .standard, now: Date = Date()) -> QuickEntryDraft {
        plan(for: payment, context: context, defaults: defaults, now: now).draft
    }

    /// The same payment filed under the category the user picked in the
    /// inbox («Выбрать категорию»).
    static func draft(for payment: PendingPayment, categoryId: String, context: QuickEntryContext, defaults: UserDefaults = .standard, now: Date = Date()) -> QuickEntryDraft {
        draft(for: payment, context: context, category: .category(categoryId), accountId: nil, defaults: defaults, now: now)
    }

    /// `accountId` — picked in the row; nil = the card's account
    /// (`CardAccountMemory`) or the usual default.
    private static func draft(
        for payment: PendingPayment,
        context: QuickEntryContext,
        category: QuickEntryOverrides.CategoryChoice,
        accountId: String?,
        defaults: UserDefaults,
        now: Date
    ) -> QuickEntryDraft {
        let merchant = PendingPayment.clean(payment.merchant) ?? ""
        let currency = payment.currencyCode.flatMap { Currency(code: $0)?.code }
        return QuickEntryEngine.draft(
            text: merchant,
            mode: .expense,
            overrides: QuickEntryOverrides(
                type: .expense,
                amount: payment.amount,
                currencyCode: currency,
                currencyDefault: currency.map { .code($0) } ?? .account,
                accountId: accountId ?? CardAccountMemory.accountId(for: payment.card, context: context, defaults: defaults),
                category: category,
                date: payment.date,
                description: merchant
            ),
            context: context,
            now: now
        )
    }

    /// The full form, prefilled the same way («Изменить»), «Оплачено с»
    /// and what was already picked in the row included.
    static func formPrefill(
        for payment: PendingPayment,
        context: QuickEntryContext,
        sharedAccountIds: Set<String> = [],
        choice: Choice = Choice(),
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> TransactionFormPrefill {
        let plan = plan(for: payment, context: context, sharedAccountIds: sharedAccountIds, choice: choice, defaults: defaults, now: now)
        let draft = plan.draft
        let accountCurrency = context.account(draft.accountId)?.currency.uppercased() ?? context.fallbackCurrency
        let entry = draft.currencyCode.uppercased()
        return TransactionFormPrefill(
            type: .expense,
            amount: draft.amount,
            currencyCode: entry == accountCurrency ? nil : entry,
            accountId: draft.accountId,
            categoryId: draft.categoryId,
            date: payment.date,
            description: draft.description,
            paymentSourceId: plan.paymentSourceId
        )
    }
}
